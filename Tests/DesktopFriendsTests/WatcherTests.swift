import Foundation
import Testing
@testable import DesktopFriends

/// Pure logic of the focus watcher: site matching, work schedule, escalation, breaks and saved config.
struct WatcherTests {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// A UTC date. 2024-01-01 is a Monday.
    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: Host parsing and matching

    @Test func hostParsingHandlesCommonShapes() {
        #expect(DistractionMatcher.host(of: "https://reddit.com/r/swift") == "reddit.com")
        #expect(DistractionMatcher.host(of: "reddit.com/r/x") == "reddit.com")
        #expect(DistractionMatcher.host(of: "https://www.youtube.com/watch?v=abc") == "youtube.com")
        #expect(DistractionMatcher.host(of: "http://localhost:3000/page") == "localhost")
        #expect(DistractionMatcher.host(of: "https://example.com:8443/a?b=c#d") == "example.com")
        #expect(DistractionMatcher.host(of: "example.com:8080") == "example.com")
        #expect(DistractionMatcher.host(of: "HTTPS://WWW.Reddit.COM/R/Swift") == "reddit.com")
        #expect(DistractionMatcher.host(of: "  https://old.reddit.com  ") == "old.reddit.com")
        #expect(DistractionMatcher.host(of: "github.com/login?next=https://reddit.com") == "github.com")
    }

    @Test func hostIsNilForEmptyAndNonWebURLs() {
        let notWeb = ["", "   ", "about:blank", "chrome://settings", "file:///Users/me/page.html", "https://", "mailto:me@example.com"]
        for text in notWeb {
            #expect(DistractionMatcher.host(of: text) == nil, "\(text) should have no host")
        }
    }

    @Test func normalizedDomainCleansTypedEntries() {
        #expect(DistractionMatcher.normalizedDomain("  Reddit.com ") == "reddit.com")
        #expect(DistractionMatcher.normalizedDomain("https://www.Reddit.com/r/swift") == "reddit.com")
        #expect(DistractionMatcher.normalizedDomain("*.youtube.com") == "youtube.com")
        #expect(DistractionMatcher.normalizedDomain("x.com:443/home") == "x.com")
    }

    @Test func matchingCoversSubdomainsButStopsAtADot() {
        #expect(DistractionMatcher.matches(host: "reddit.com", domain: "reddit.com"))
        #expect(DistractionMatcher.matches(host: "old.reddit.com", domain: "reddit.com"))
        #expect(!DistractionMatcher.matches(host: "notreddit.com", domain: "reddit.com"))
        #expect(!DistractionMatcher.matches(host: "reddit.com", domain: "old.reddit.com"))
        #expect(!DistractionMatcher.matches(host: "reddit.com.example.org", domain: "reddit.com"))
        #expect(!DistractionMatcher.matches(host: "reddit.com", domain: ""))
    }

    // MARK: Blocked and quiet

    @Test func defaultConfigBlocksTheUsualSites() {
        let config = WatcherConfig()
        for url in ["https://x.com/home", "https://old.reddit.com/r/all", "https://m.youtube.com/watch?v=1", "www.twitter.com"] {
            #expect(DistractionMatcher.isBlocked(url: url, bundleID: "com.apple.Safari", config: config), "\(url) should be blocked")
        }
        for url in ["https://github.com/apple/swift", "https://netflix.com", "https://notreddit.com", "about:blank", ""] {
            #expect(!DistractionMatcher.isBlocked(url: url, bundleID: "com.apple.Safari", config: config), "\(url) should be fine")
        }
        #expect(!DistractionMatcher.isBlocked(url: nil, bundleID: nil, config: config))
    }

    @Test func allowlistDomainOverridesABlock() {
        var config = WatcherConfig()
        config.blockedDomains = ["Google.com"]
        config.allowlist = ["docs.google.com"]
        #expect(DistractionMatcher.isBlocked(url: "https://mail.google.com/mail", bundleID: nil, config: config))
        #expect(!DistractionMatcher.isBlocked(url: "https://docs.google.com/document/d/1", bundleID: nil, config: config))

        config = WatcherConfig()
        config.allowlist = ["https://www.reddit.com/"]
        #expect(!DistractionMatcher.isBlocked(url: "https://old.reddit.com/r/all", bundleID: nil, config: config))
        #expect(DistractionMatcher.isBlocked(url: "https://x.com", bundleID: nil, config: config))
    }

    @Test func allowlistURLPrefixOnlyAllowsThatPath() {
        var config = WatcherConfig()
        config.allowlist = ["youtube.com/watch?v=abc", "https://reddit.com/r/swift"]
        #expect(!DistractionMatcher.isBlocked(url: "https://www.youtube.com/watch?v=abc&t=10", bundleID: nil, config: config))
        #expect(DistractionMatcher.isBlocked(url: "https://www.youtube.com/watch?v=zzz", bundleID: nil, config: config))
        #expect(DistractionMatcher.isBlocked(url: "https://www.youtube.com/", bundleID: nil, config: config))
        #expect(!DistractionMatcher.isBlocked(url: "https://old.reddit.com/r/swift/comments/1", bundleID: nil, config: config))
        #expect(DistractionMatcher.isBlocked(url: "https://reddit.com/r/all", bundleID: nil, config: config))
        #expect(DistractionMatcher.isBlocked(url: "https://reddit.com", bundleID: nil, config: config))
    }

    @Test func blockedAppsMatchByBundleID() {
        var config = WatcherConfig()
        config.blockedApps = ["com.valvesoftware.Steam"]
        #expect(DistractionMatcher.isBlocked(url: nil, bundleID: "com.valvesoftware.steam", config: config))
        #expect(!DistractionMatcher.isBlocked(url: nil, bundleID: "com.apple.dt.Xcode", config: config))
        #expect(!DistractionMatcher.isBlocked(url: nil, bundleID: nil, config: config))
    }

    @Test func disabledConfigBlocksNothing() {
        var config = WatcherConfig()
        config.blockedApps = ["com.valvesoftware.steam"]
        config.enabled = false
        #expect(!DistractionMatcher.isBlocked(url: "https://reddit.com", bundleID: nil, config: config))
        #expect(!DistractionMatcher.isBlocked(url: nil, bundleID: "com.valvesoftware.steam", config: config))
    }

    @Test func quietModeCoversCallsAndTheManualSwitch() {
        var config = WatcherConfig()
        #expect(DistractionMatcher.isQuiet(url: nil, bundleID: "us.zoom.xos", config: config))
        #expect(DistractionMatcher.isQuiet(url: nil, bundleID: "com.apple.facetime", config: config))
        #expect(DistractionMatcher.isQuiet(url: "https://meet.google.com/abc-defg-hij", bundleID: "com.google.Chrome", config: config))
        #expect(!DistractionMatcher.isQuiet(url: "https://google.com", bundleID: "com.google.Chrome", config: config))
        #expect(!DistractionMatcher.isQuiet(url: nil, bundleID: nil, config: config))
        config.manualQuiet = true
        #expect(DistractionMatcher.isQuiet(url: nil, bundleID: nil, config: config))
    }

    // MARK: Work schedule

    @Test func scheduleIsActiveOnWorkdaysInsideWorkHours() {
        let schedule = WorkSchedule()
        #expect(schedule.isActive(at: Self.date(2024, 1, 1, 10), calendar: Self.utc))
        #expect(schedule.isActive(at: Self.date(2024, 1, 1, 9), calendar: Self.utc))
        #expect(schedule.isActive(at: Self.date(2024, 1, 5, 17, 59), calendar: Self.utc))
        // Outside hours.
        #expect(!schedule.isActive(at: Self.date(2024, 1, 1, 8, 59), calendar: Self.utc))
        #expect(!schedule.isActive(at: Self.date(2024, 1, 1, 18), calendar: Self.utc))
        // Saturday and Sunday.
        #expect(!schedule.isActive(at: Self.date(2024, 1, 6, 10), calendar: Self.utc))
        #expect(!schedule.isActive(at: Self.date(2024, 1, 7, 10), calendar: Self.utc))
    }

    @Test func disabledScheduleIsAlwaysActive() {
        var schedule = WorkSchedule()
        schedule.enabled = false
        #expect(schedule.isActive(at: Self.date(2024, 1, 6, 3), calendar: Self.utc))
    }

    @Test func sameStartAndEndMeansTheWholeDay() {
        var schedule = WorkSchedule()
        schedule.startMinute = 8 * 60
        schedule.endMinute = 8 * 60
        #expect(schedule.isActive(at: Self.date(2024, 1, 1, 0), calendar: Self.utc))
        #expect(schedule.isActive(at: Self.date(2024, 1, 1, 23, 59), calendar: Self.utc))
        #expect(!schedule.isActive(at: Self.date(2024, 1, 6, 12), calendar: Self.utc))
    }

    @Test func overnightRangeBelongsToTheDayItStartedOn() {
        var schedule = WorkSchedule()
        schedule.weekdays = [6] // Friday
        schedule.startMinute = 22 * 60
        schedule.endMinute = 2 * 60
        #expect(schedule.isActive(at: Self.date(2024, 1, 5, 23), calendar: Self.utc))
        // Saturday 01:00 is still Friday's shift.
        #expect(schedule.isActive(at: Self.date(2024, 1, 6, 1), calendar: Self.utc))
        #expect(!schedule.isActive(at: Self.date(2024, 1, 6, 2), calendar: Self.utc))
        #expect(!schedule.isActive(at: Self.date(2024, 1, 6, 23), calendar: Self.utc))
        // Friday 01:00 would be Thursday's shift, and Thursday is not listed.
        #expect(!schedule.isActive(at: Self.date(2024, 1, 5, 1), calendar: Self.utc))
        #expect(!schedule.isActive(at: Self.date(2024, 1, 5, 12), calendar: Self.utc))
    }

    // MARK: Escalation

    @Test func stagesAreEnteredAtTheirTimes() {
        var engine = EscalationEngine()
        #expect(engine.stage == .calm)
        let first = engine.update(isDistracted: true, dt: 0)
        #expect(first == [.entered(.notice)])
        var fired: [Double: EscalationEvent] = [:]
        for _ in 0..<60 {
            for event in engine.update(isDistracted: true, dt: 1) {
                fired[engine.distractedSeconds] = event
            }
        }
        #expect(fired == [15: .entered(.stare), 45: .entered(.bark)])
        #expect(engine.stage == .bark)
        #expect(engine.distractedSeconds == 60)
    }

    @Test func closeIsOnlyEnteredWhenEnabled() {
        var off = EscalationEngine()
        _ = off.update(isDistracted: true, dt: 89)
        let muchLater = off.update(isDistracted: true, dt: 500)
        #expect(muchLater.isEmpty)
        #expect(off.stage == .bark)

        var on = EscalationEngine(closeEnabled: true)
        _ = on.update(isDistracted: true, dt: 89)
        #expect(on.stage == .bark)
        let atNinety = on.update(isDistracted: true, dt: 1)
        #expect(atNinety == [.entered(.close)])
        let after = on.update(isDistracted: true, dt: 100)
        #expect(after.isEmpty)
        #expect(on.stage == .close)
    }

    @Test func bigStepEntersSeveralStagesInOrder() {
        var engine = EscalationEngine(closeEnabled: true)
        let first = engine.update(isDistracted: true, dt: 50)
        #expect(first == [.entered(.notice), .entered(.stare), .entered(.bark)])
        let second = engine.update(isDistracted: true, dt: 50)
        #expect(second == [.entered(.close)])
    }

    @Test func leavingRelaxesOnceAndReenteringStartsOver() {
        var engine = EscalationEngine()
        _ = engine.update(isDistracted: true, dt: 20)
        #expect(engine.stage == .stare)
        let left = engine.update(isDistracted: false, dt: 1)
        #expect(left == [.relaxed(from: .stare)])
        #expect(engine.stage == .calm)
        #expect(engine.distractedSeconds == 0)
        let stillAway = engine.update(isDistracted: false, dt: 1)
        #expect(stillAway.isEmpty)

        let back = engine.update(isDistracted: true, dt: 1)
        #expect(back == [.entered(.notice)])
        let waiting = engine.update(isDistracted: true, dt: 13)
        #expect(waiting.isEmpty)
        let atFifteen = engine.update(isDistracted: true, dt: 1)
        #expect(atFifteen == [.entered(.stare)])
    }

    @Test func noticeDelayKeepsTheDogCalmAtFirst() {
        var timings = EscalationTimings()
        timings.notice = 5
        var engine = EscalationEngine(timings: timings)
        let early = engine.update(isDistracted: true, dt: 4)
        #expect(early.isEmpty)
        #expect(engine.stage == .calm)
        // Leaving while still calm reports nothing, but the timer starts over.
        let left = engine.update(isDistracted: false, dt: 1)
        #expect(left.isEmpty)
        #expect(engine.distractedSeconds == 0)
        let noticed = engine.update(isDistracted: true, dt: 5)
        #expect(noticed == [.entered(.notice)])
    }

    // MARK: Snooze

    @Test func snoozeIsLimitedPerDayAndResetsTheNextDay() {
        var snooze = SnoozeState()
        let morning = Self.date(2024, 1, 1, 9)
        #expect(snooze.remaining(limit: 3, at: morning, calendar: Self.utc) == 3)
        for _ in 0..<3 {
            let started = snooze.start(minutes: 5, limit: 3, at: morning, calendar: Self.utc)
            #expect(started)
        }
        #expect(snooze.remaining(limit: 3, at: morning, calendar: Self.utc) == 0)

        let before = snooze
        let fourth = snooze.start(minutes: 5, limit: 3, at: Self.date(2024, 1, 1, 23, 59), calendar: Self.utc)
        #expect(!fourth)
        #expect(snooze == before)

        let nextDay = Self.date(2024, 1, 2, 0, 1)
        #expect(snooze.remaining(limit: 3, at: nextDay, calendar: Self.utc) == 3)
        let startedNextDay = snooze.start(minutes: 5, limit: 3, at: nextDay, calendar: Self.utc)
        #expect(startedNextDay)
        #expect(snooze.day == "2024-01-02")
        #expect(snooze.usedToday == 1)
    }

    @Test func snoozeLastsUntilItsEndTime() {
        var snooze = SnoozeState()
        let start = Self.date(2024, 1, 1, 10)
        #expect(!snooze.isSnoozed(at: start))
        let started = snooze.start(minutes: 5, limit: 3, at: start, calendar: Self.utc)
        #expect(started)
        #expect(snooze.until == Self.date(2024, 1, 1, 10, 5))
        #expect(snooze.isSnoozed(at: start))
        #expect(snooze.isSnoozed(at: Self.date(2024, 1, 1, 10, 4)))
        #expect(!snooze.isSnoozed(at: Self.date(2024, 1, 1, 10, 5)))
        #expect(SnoozeState.dayKey(start, calendar: Self.utc) == "2024-01-01")
    }

    // MARK: Saved config

    @Test func emptyJSONDecodesToDefaults() throws {
        let config = try JSONDecoder().decode(WatcherConfig.self, from: Data("{}".utf8))
        #expect(config == WatcherConfig())
        #expect(config.blockedDomains.contains("reddit.com"))
        #expect(config.schedule.weekdays == [2, 3, 4, 5, 6])
        #expect(config.timings.stare == 15)
    }

    @Test func partialJSONKeepsTheOtherDefaults() throws {
        let json = #"{"blockedDomains": ["news.ycombinator.com"], "closeTabEnabled": true, "schedule": {"startMinute": 600}, "timings": {"bark": 30}}"#
        let config = try JSONDecoder().decode(WatcherConfig.self, from: Data(json.utf8))
        var expected = WatcherConfig()
        expected.blockedDomains = ["news.ycombinator.com"]
        expected.closeTabEnabled = true
        expected.schedule.startMinute = 600
        expected.timings.bark = 30
        #expect(config == expected)
    }

    @Test func configSurvivesARoundTrip() throws {
        var config = WatcherConfig()
        config.allowlist = ["youtube.com/watch?v=abc"]
        config.schedule.weekdays = [1, 7]
        config.timings.close = 120
        config.manualQuiet = true
        let decoded = try JSONDecoder().decode(WatcherConfig.self, from: JSONEncoder().encode(config))
        #expect(decoded == config)
    }
}
