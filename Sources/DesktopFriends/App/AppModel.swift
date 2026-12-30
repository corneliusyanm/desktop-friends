import AppKit
import Observation
import ServiceManagement

/// App-wide state shown in the menu bar and the settings window, and the glue between the
/// overlay, the watcher, the focus timer and the stats.
@MainActor
@Observable
final class AppModel {
    private(set) var dogsVisible = true
    private(set) var walksOnScreenEdge: Bool
    private(set) var soundMuted: Bool
    private(set) var soundVolume: Float
    private(set) var snoozesLeft = 0
    private(set) var snoozedUntil: Date?
    private(set) var permissionNeededFor: String?
    private(set) var stage: EscalationStage = .calm
    private(set) var focusText: String?
    private(set) var launchAtLogin = false
    private(set) var launchAtLoginError: String?
    /// One line for the menu: is the watcher on right now, and why not if it is off.
    private(set) var watcherStatus = "Watcher: starting"
    /// One line for the menu: today's numbers.
    private(set) var todayText = ""
    /// Bumped whenever stats or the watcher config change, so views refresh.
    private(set) var revision = 0

    @ObservationIgnored let settings = SettingsStore()
    @ObservationIgnored let stats: StatsStore
    @ObservationIgnored private let sound: SoundPlayer
    @ObservationIgnored private var overlay: OverlayController?
    @ObservationIgnored private(set) var watcher: WatcherController?
    @ObservationIgnored private var focus = FocusTimer()
    @ObservationIgnored private var focusTimer: Timer?
    @ObservationIgnored private var buffers: [String: TextBuffer] = [:]

    /// The text behind one of the settings lists (made once, then kept while the app runs).
    func buffer(_ key: String, _ lines: [String]) -> TextBuffer {
        if let existing = buffers[key] { return existing }
        let made = TextBuffer(lines.joined(separator: "\n"))
        buffers[key] = made
        return made
    }

    init() {
        let saved = settings.settings
        walksOnScreenEdge = saved.ground == .screenEdge
        soundMuted = saved.soundMuted
        soundVolume = saved.soundVolume
        stats = StatsStore(fileURL: settings.fileURL?.deletingLastPathComponent().appending(path: "stats.json"))
        sound = SoundPlayer(resources: DebugOptions.resources)
        sound.muted = saved.soundMuted
        sound.volume = saved.soundVolume
    }

    func start() {
        let overlay = OverlayController(settings: settings, sound: sound)
        overlay.start()
        self.overlay = overlay

        let watcher = WatcherController(settings: settings, stats: stats, sound: sound)
        watcher.onEscalation = { [weak self] event in
            self?.overlay?.handle(event)
        }
        watcher.onReturn = { [weak self] in self?.overlay?.greetReturn() }
        watcher.onChange = { [weak self] in self?.refresh() }
        watcher.start()
        self.watcher = watcher
        launchAtLogin = SMAppService.mainApp.status == .enabled
        refresh()
    }

    private func refresh() {
        guard let watcher else { return }
        snoozesLeft = watcher.snoozesLeft
        snoozedUntil = watcher.isSnoozed ? watcher.snooze.until : nil
        permissionNeededFor = watcher.needsPermissionFor
        stage = watcher.engine.stage
        if !watcher.config.enabled {
            watcherStatus = "Watcher: off"
        } else if watcher.isSnoozed {
            watcherStatus = "Watcher: on a break"
        } else if !watcher.isWatchingNow {
            watcherStatus = "Watcher: off (outside work hours)"
        } else {
            switch watcher.engine.stage {
            case .calm: watcherStatus = "Watcher: on"
            case .notice: watcherStatus = "Watcher: a dog noticed a blocked site"
            case .stare: watcherStatus = "Watcher: a dog is staring at you"
            case .bark, .close: watcherStatus = "Watcher: the dogs are barking"
            }
        }
        let today = stats.today()
        todayText = "Today: \(today.distractionEvents) slips, \(Int((today.secondsOnBlocked / 60).rounded())) min on blocked sites"
        revision += 1
    }

    // MARK: Menu actions

    func toggleDogs() {
        dogsVisible.toggle()
        overlay?.setVisible(dogsVisible)
    }

    func setWalksOnScreenEdge(_ on: Bool) {
        settings.update { $0.ground = on ? .screenEdge : .dockTop }
        walksOnScreenEdge = on
        overlay?.layoutChanged()
    }

    func setSoundMuted(_ muted: Bool) {
        settings.update { $0.soundMuted = muted }
        soundMuted = muted
        sound.muted = muted
    }

    func setSoundVolume(_ volume: Float) {
        settings.update { $0.soundVolume = volume }
        soundVolume = volume
        sound.volume = volume
    }

    var stripHeight: Double { settings.settings.stripHeight }

    func setStripHeight(_ height: Double) {
        settings.update { $0.stripHeight = height }
        overlay?.layoutChanged()
        revision += 1
    }

    // MARK: Dogs and screens

    /// Names of the connected screens, the main one first.
    var screenNames: [String] {
        var seen = Set<String>()
        return NSScreen.screens.map(\.localizedName).filter { seen.insert($0).inserted }
    }

    func dogSize(onScreen name: String) -> Double { settings.settings.size(onScreen: name) }

    func setDogSize(_ size: Double, onScreen name: String) {
        settings.update { $0.screenSizes[name] = (size * 20).rounded() / 20 }
        overlay?.layoutChanged()
        revision += 1
    }

    var walksBetweenScreens: Bool { settings.settings.walksBetweenScreens }

    func setWalksBetweenScreens(_ on: Bool) {
        settings.update { $0.walksBetweenScreens = on }
        revision += 1
    }

    var dogsEnergy: Liveliness { settings.settings.dogsEnergy }

    func setDogsEnergy(_ level: Liveliness) {
        settings.update { $0.dogsEnergy = level }
        overlay?.energyChanged()
        revision += 1
    }

    /// Every dog the app has, shown or hidden.
    @ObservationIgnored private(set) lazy var allPets: [(id: String, name: String)] = {
        guard let folder = DebugOptions.resources?.appending(path: "Pets"),
              let ids = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return ids.sorted().compactMap { id in
            (try? PetDefinition.load(from: folder.appending(path: "\(id)/pet.json"))).map { (id: id, name: $0.displayName) }
        }
    }()

    func isShown(_ pet: String) -> Bool { settings.settings.pets.contains(pet) }

    func setShown(_ pet: String, _ on: Bool) {
        settings.update { saved in
            saved.pets.removeAll { $0 == pet }
            if on { saved.pets.append(pet) }
        }
        overlay?.petsChanged()
        revision += 1
    }

    /// Apps with a Dock icon that are running now, for the "add a blocked app" menu.
    var runningApps: [(id: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { (id: $0, name: app.localizedName ?? $0) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func addBlockedApp(_ bundleID: String) {
        guard !watcherConfig.blockedApps.contains(bundleID) else { return }
        updateWatcher { $0.blockedApps.append(bundleID) }
        buffers["apps"]?.text = watcherConfig.blockedApps.joined(separator: "\n")
    }

    func giveTreat() { overlay?.giveTreat() }
    func throwBall() { overlay?.throwBall() }

    func takeBreak() {
        watcher?.startSnooze()
        refresh()
    }

    var watcherConfig: WatcherConfig { watcher?.config ?? settings.settings.watcher }

    func updateWatcher(_ change: (inout WatcherConfig) -> Void) {
        watcher?.update(change)
        refresh()
    }

    // MARK: Focus timer

    var isFocusing: Bool { focus.phase == .focusing }

    func startFocus(minutes: Int) {
        focus.start(minutes: minutes)
        overlay?.setNapping(true)
        focusText = focus.remainingText
        focusTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        focusTimer = timer
    }

    func cancelFocus() {
        focus.cancel()
        endFocus()
    }

    private func focusTick() {
        if case .finished(let minutes)? = focus.update(dt: 1) {
            stats.recordFocusSession(minutes: Double(minutes))
            focus.acknowledge()
            endFocus()
        } else {
            focusText = focus.remainingText
        }
    }

    private func endFocus() {
        focusTimer?.invalidate()
        focusTimer = nil
        focusText = nil
        overlay?.setNapping(false)
        revision += 1
    }

    // MARK: Launch at login (opt in)

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: About

    func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(
            string: "All three dogs were made for this app.\nBark sounds by qubodup, Wdomino and renprowler (freesound.org), CC0.\nNo network, no tracking. Everything stays on this Mac.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationName: "Desktop Friends"])
    }
}
