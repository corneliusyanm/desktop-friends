import AppKit
import CoreGraphics

/// The distraction watcher: follows the frontmost app, reads the browser tab while a browser
/// is in front, runs the escalation, and reports what the dogs should do.
@MainActor
final class WatcherController {
    /// Escalation steps for the dogs to act out.
    var onEscalation: ((EscalationEvent) -> Void)?
    /// The user came back after a long time away.
    var onReturn: (() -> Void)?
    /// Something the menu shows has changed (snooze, permission, stage).
    var onChange: (() -> Void)?

    private(set) var config: WatcherConfig
    private(set) var snooze: SnoozeState
    private(set) var engine: EscalationEngine
    private(set) var frontBundleID: String?
    private(set) var currentURL: String?
    /// A browser we may not read yet (Automation permission missing).
    private(set) var needsPermissionFor: String?
    private(set) var isQuiet = false

    private let settings: SettingsStore
    private let stats: StatsStore
    private let browser = BrowserReader()
    private let sound: SoundPlayer
    private var timer: Timer?
    private var lastTick = Date()
    private var lastRead = Date.distantPast
    private var wasAwaySeconds: Double = 0
    private var wasSnoozed = false
    private var ticks = 0
    private var observer: NSObjectProtocol?

    /// Minutes away before the dogs greet you on return.
    static let awayMinutes: Double = 10

    init(settings: SettingsStore, stats: StatsStore, sound: SoundPlayer) {
        self.settings = settings
        self.stats = stats
        self.sound = sound
        config = settings.settings.watcher
        snooze = settings.settings.snooze
        engine = EscalationEngine(timings: config.timings, closeEnabled: config.closeTabEnabled)
        if fakeDistraction {
            // Test run: short timings, no stats, nothing closed.
            engine = EscalationEngine(timings: EscalationTimings(notice: 0, stare: 4, bark: 9, close: 900), closeEnabled: false)
        }
    }

    /// `DF_FAKE_DISTRACTION=1` (debug builds): pretend a blocked site is open from second 3 to 22.
    private let fakeDistraction = DebugOptions.env["DF_FAKE_DISTRACTION"] == "1"
    private let startedAt = Date()

    func start() {
        frontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            MainActor.assumeIsolated {
                self?.frontBundleID = id
                self?.currentURL = nil
                self?.lastRead = .distantPast
            }
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Settings and snooze

    func update(_ change: (inout WatcherConfig) -> Void) {
        change(&config)
        settings.update { $0.watcher = config }
        engine.timings = config.timings
        engine.closeEnabled = config.closeTabEnabled
        onChange?()
    }

    var snoozesLeft: Int {
        snooze.remaining(limit: config.snoozesPerDay, at: Date(), calendar: .current)
    }

    var isSnoozed: Bool { snooze.isSnoozed(at: Date()) }

    /// Starts a break. Returns false when today's breaks are used up.
    @discardableResult
    func startSnooze() -> Bool {
        let started = snooze.start(minutes: config.snoozeMinutes, limit: config.snoozesPerDay, at: Date(), calendar: .current)
        if started {
            settings.update { $0.snooze = snooze }
            onChange?()
        }
        return started
    }

    var isWatchingNow: Bool {
        config.enabled && config.schedule.isActive(at: Date(), calendar: .current)
    }

    // MARK: Tick

    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 5)
        lastTick = now
        checkReturn()
        // Keep the menu fresh: when a break ends, and once a minute (new day, work hours).
        ticks += 1
        let snoozed = snooze.isSnoozed(at: now)
        if snoozed != wasSnoozed || ticks % 60 == 0 {
            wasSnoozed = snoozed
            onChange?()
        }

        let bundleID = frontBundleID
        if let bundleID, BrowserReader.isBrowser(bundleID), isWatchingNow || fakeDistraction, !snooze.isSnoozed(at: now) {
            // Read the tab every 2 seconds, and only while the browser is in front.
            if now.timeIntervalSince(lastRead) >= 2 {
                lastRead = now
                switch browser.activeTabURL(bundleID: bundleID, now: now) {
                case .url(let url):
                    currentURL = url
                    setNeedsPermission(nil)
                case .none:
                    currentURL = nil
                    setNeedsPermission(nil)
                case .notPermitted:
                    currentURL = nil
                    setNeedsPermission(bundleID)
                }
            }
        } else {
            // Not a browser, outside work hours, or on a break: nothing is read or kept.
            currentURL = nil
        }

        let quiet = DistractionMatcher.isQuiet(url: currentURL, bundleID: bundleID, config: config)
        if quiet != isQuiet {
            isQuiet = quiet
            sound.quiet = quiet
            onChange?()
        }

        var distracted = isWatchingNow && !snooze.isSnoozed(at: now)
            && DistractionMatcher.isBlocked(url: currentURL, bundleID: bundleID, config: config)
        if fakeDistraction {
            let t = now.timeIntervalSince(startedAt)
            distracted = t > 3 && t < 22
        } else if distracted {
            stats.addBlockedTime(dt, at: now)
        }
        for event in engine.update(isDistracted: distracted, dt: dt) {
            switch event {
            case .entered(.notice) where !fakeDistraction: stats.recordDistraction(at: now)
            case .entered(.bark) where !fakeDistraction: stats.recordBark(at: now)
            case .entered(.close): closeDistraction(bundleID: bundleID)
            case .relaxed: stats.flush()
            default: break
            }
            debugLog("watcher: \(event) (\(currentURL ?? bundleID ?? "?"))")
            onEscalation?(event)
            onChange?()
        }
    }

    private func setNeedsPermission(_ bundleID: String?) {
        guard bundleID != needsPermissionFor else { return }
        needsPermissionFor = bundleID
        onChange?()
    }

    /// The optional last step: close the tab, or hide the app when it is not a readable browser.
    private func closeDistraction(bundleID: String?) {
        guard config.closeTabEnabled, let bundleID else { return }
        if BrowserReader.isBrowser(bundleID), currentURL != nil, browser.closeActiveTab(bundleID: bundleID) {
            currentURL = nil
            lastRead = .distantPast
        } else {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.hide()
        }
    }

    /// Greets you when you come back after `awayMinutes` without touching the Mac.
    /// `secondsSinceLastEventType` needs no permission.
    private func checkReturn() {
        guard let anyInput = CGEventType(rawValue: ~0) else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        if idle < 5, wasAwaySeconds >= Self.awayMinutes * 60 {
            debugLog("watcher: back after \(Int(wasAwaySeconds)) s away")
            onReturn?()
        }
        wasAwaySeconds = idle
    }
}
