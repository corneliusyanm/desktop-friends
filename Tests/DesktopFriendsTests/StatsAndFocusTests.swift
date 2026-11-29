import Foundation
import Testing
@testable import DesktopFriends

/// Local stats: day buckets, the JSON file, throttled writes and the day cap.
struct StatsStoreTests {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// A fixed UTC date built from parts.
    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return utc.date(from: parts)!
    }

    /// A fresh folder path for one test. The folder is not created here.
    static func tempFolder() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DesktopFriendsTests-\(UUID().uuidString)", isDirectory: true)
    }

    static func fileExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @MainActor @Test func recordsLandOnTheRightDay() {
        let store = StatsStore(fileURL: nil, calendar: Self.utc)
        let noon = Self.date(2026, 3, 5)
        store.recordDistraction(at: noon)
        store.recordDistraction(at: noon.addingTimeInterval(60))
        store.recordBark(at: noon)
        store.recordFocusSession(minutes: 25, at: noon)
        store.addBlockedTime(12.5, at: noon)

        #expect(StatsStore.dayKey(noon, calendar: Self.utc) == "2026-03-05")
        #expect(store.days.count == 1)
        let today = store.today(at: noon)
        #expect(today.day == "2026-03-05")
        #expect(today.id == "2026-03-05")
        #expect(today.distractionEvents == 2)
        #expect(today.barks == 1)
        #expect(today.focusSessions == 1)
        #expect(today.focusMinutes == 25)
        #expect(today.secondsOnBlocked == 12.5)
    }

    @MainActor @Test func newDayStartsNewEntry() {
        let store = StatsStore(fileURL: nil, calendar: Self.utc)
        store.recordBark(at: Self.date(2026, 3, 5, 23, 59, 30))
        store.recordBark(at: Self.date(2026, 3, 6, 0, 0, 30))
        store.recordBark(at: Self.date(2026, 3, 6, 9))

        #expect(store.days.map(\.day) == ["2026-03-05", "2026-03-06"])
        #expect(store.days.map(\.barks) == [1, 2])
    }

    @MainActor @Test func todayIsZerosWhenNothingRecorded() {
        let store = StatsStore(fileURL: nil, calendar: Self.utc)
        store.recordBark(at: Self.date(2026, 3, 5))

        let other = store.today(at: Self.date(2026, 3, 9))
        #expect(other == DayStats(day: "2026-03-09"))
        // Asking must not add an entry.
        #expect(store.days.count == 1)
    }

    @MainActor @Test func olderDayIsInsertedInOrder() {
        let store = StatsStore(fileURL: nil, calendar: Self.utc)
        store.recordBark(at: Self.date(2026, 3, 7))
        store.recordBark(at: Self.date(2026, 3, 5))
        store.recordBark(at: Self.date(2026, 3, 6))
        #expect(store.days.map(\.day) == ["2026-03-05", "2026-03-06", "2026-03-07"])
    }

    @MainActor @Test func saveAndReloadRoundTrip() {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // The nested folder does not exist yet. The store must create it.
        let file = folder.appendingPathComponent("nested/stats.json")

        let store = StatsStore(fileURL: file, calendar: Self.utc)
        store.recordDistraction(at: Self.date(2026, 3, 5))
        store.recordBark(at: Self.date(2026, 3, 5))
        store.recordFocusSession(minutes: 50, at: Self.date(2026, 3, 6))
        store.addBlockedTime(42, at: Self.date(2026, 3, 6))
        store.flush()
        #expect(Self.fileExists(file))

        let reloaded = StatsStore(fileURL: file, calendar: Self.utc)
        #expect(reloaded.days == store.days)
        #expect(reloaded.days.count == 2)
        #expect(reloaded.today(at: Self.date(2026, 3, 6)).secondsOnBlocked == 42)
    }

    @MainActor @Test func brokenFileStartsEmpty() throws {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("stats.json")
        try Data("{ this is not json".utf8).write(to: file)

        let store = StatsStore(fileURL: file, calendar: Self.utc)
        #expect(store.days.isEmpty)

        // The next save replaces the broken file with a good one.
        store.recordBark(at: Self.date(2026, 3, 5))
        let reloaded = StatsStore(fileURL: file, calendar: Self.utc)
        #expect(reloaded.days.map(\.barks) == [1])
    }

    @MainActor @Test func missingFileStartsEmptyAndMemoryOnlyWorks() {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("stats.json")
        #expect(StatsStore(fileURL: file, calendar: Self.utc).days.isEmpty)
        // Opening a store alone writes nothing.
        #expect(!Self.fileExists(file))

        let memory = StatsStore(fileURL: nil, calendar: Self.utc)
        memory.recordBark(at: Self.date(2026, 3, 5))
        memory.flush()
        #expect(memory.days.count == 1)
    }

    @Test func missingKeysKeepDefaults() throws {
        let json = Data(#"[{"day":"2026-03-05","barks":3}]"#.utf8)
        let days = try JSONDecoder().decode([DayStats].self, from: json)
        var expected = DayStats(day: "2026-03-05")
        expected.barks = 3
        #expect(days == [expected])
    }

    @MainActor @Test func recentFillsGapsWithZerosOldestFirst() {
        let store = StatsStore(fileURL: nil, calendar: Self.utc)
        store.recordBark(at: Self.date(2026, 2, 26))
        store.recordDistraction(at: Self.date(2026, 3, 1))
        store.recordFocusSession(minutes: 25, at: Self.date(2026, 3, 3))
        // Older than the window, must not show up.
        store.recordBark(at: Self.date(2026, 2, 20))

        let week = store.recent(7, endingAt: Self.date(2026, 3, 3, 23, 30))
        #expect(week.map(\.day) == [
            "2026-02-25", "2026-02-26", "2026-02-27", "2026-02-28",
            "2026-03-01", "2026-03-02", "2026-03-03",
        ])
        #expect(week.map(\.barks) == [0, 1, 0, 0, 0, 0, 0])
        #expect(week.map(\.distractionEvents) == [0, 0, 0, 0, 1, 0, 0])
        #expect(week.map(\.focusSessions) == [0, 0, 0, 0, 0, 0, 1])
        #expect(week[0] == DayStats(day: "2026-02-25"))

        #expect(store.recent(0, endingAt: Self.date(2026, 3, 3)).isEmpty)
        #expect(store.recent(1, endingAt: Self.date(2026, 3, 3)).map(\.day) == ["2026-03-03"])
        // Asking must not add entries.
        #expect(store.days.count == 4)
    }

    @MainActor @Test func blockedTimeWaitsForFlush() {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("stats.json")
        let store = StatsStore(fileURL: file, calendar: Self.utc)
        let start = Self.date(2026, 3, 5)

        store.addBlockedTime(1, at: start)
        #expect(!Self.fileExists(file))
        // The value is in memory right away.
        #expect(store.today(at: start).secondsOnBlocked == 1)

        store.flush()
        #expect(Self.fileExists(file))
        #expect(StatsStore(fileURL: file, calendar: Self.utc).today(at: start).secondsOnBlocked == 1)
    }

    @MainActor @Test func blockedTimeSavesAfterThirtySeconds() {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("stats.json")
        let store = StatsStore(fileURL: file, calendar: Self.utc)
        let start = Self.date(2026, 3, 5)

        store.addBlockedTime(1, at: start)
        store.addBlockedTime(1, at: start.addingTimeInterval(10))
        store.addBlockedTime(1, at: start.addingTimeInterval(29))
        #expect(!Self.fileExists(file))

        store.addBlockedTime(1, at: start.addingTimeInterval(31))
        #expect(Self.fileExists(file))
        #expect(StatsStore(fileURL: file, calendar: Self.utc).today(at: start).secondsOnBlocked == 4)

        // Right after a write the next adds wait again.
        store.addBlockedTime(1, at: start.addingTimeInterval(32))
        store.addBlockedTime(1, at: start.addingTimeInterval(50))
        #expect(store.today(at: start).secondsOnBlocked == 6)
        #expect(StatsStore(fileURL: file, calendar: Self.utc).today(at: start).secondsOnBlocked == 4)

        store.addBlockedTime(1, at: start.addingTimeInterval(63))
        #expect(StatsStore(fileURL: file, calendar: Self.utc).today(at: start).secondsOnBlocked == 7)
    }

    @MainActor @Test func keepsAtMostFourHundredDays() {
        let store = StatsStore(fileURL: nil, calendar: Self.utc)
        let first = Self.date(2025, 1, 1)
        var last = first
        for offset in 0..<405 {
            last = Self.utc.date(byAdding: .day, value: offset, to: first)!
            store.recordBark(at: last)
        }

        #expect(store.days.count == 400)
        // The five oldest days are gone.
        #expect(store.days.first?.day == "2025-01-06")
        #expect(store.days.last?.day == StatsStore.dayKey(last, calendar: Self.utc))
        #expect(store.days.allSatisfy { $0.barks == 1 })
    }
}

/// Focus countdown: start, count down, finish once, cancel, restart and the texts.
struct FocusTimerTests {
    @Test func startsIdle() {
        let timer = FocusTimer()
        #expect(timer.phase == .idle)
        #expect(timer.totalSeconds == 0)
        #expect(timer.remainingSeconds == 0)
        #expect(timer.minutes == 0)
        #expect(timer.progress == 0)
        #expect(timer.remainingText == "00:00")
    }

    @Test func startBeginsFocusing() {
        var timer = FocusTimer()
        #expect(timer.start(minutes: 25) == .started(minutes: 25))
        #expect(timer.phase == .focusing)
        #expect(timer.totalSeconds == 1500)
        #expect(timer.remainingSeconds == 1500)
        #expect(timer.minutes == 25)
        #expect(timer.progress == 0)
    }

    @Test func countsDownAndReportsProgress() {
        var timer = FocusTimer()
        timer.start(minutes: 2)
        #expect(timer.update(dt: 30) == nil)
        #expect(timer.remainingSeconds == 90)
        #expect(timer.progress == 0.25)
        #expect(timer.update(dt: 30) == nil)
        #expect(timer.progress == 0.5)
        // Zero and negative steps change nothing.
        #expect(timer.update(dt: 0) == nil)
        #expect(timer.update(dt: -5) == nil)
        #expect(timer.remainingSeconds == 60)
        #expect(timer.phase == .focusing)
    }

    @Test func finishesExactlyOnce() {
        var timer = FocusTimer()
        timer.start(minutes: 1)
        var events: [FocusTimer.Event] = []
        // 0.25 s steps for 90 s: well past the end of a 1 minute session.
        for _ in 0..<360 {
            if let event = timer.update(dt: 0.25) { events.append(event) }
        }
        #expect(events == [.finished(minutes: 1)])
        #expect(timer.phase == .finished)
        #expect(timer.remainingSeconds == 0)
        #expect(timer.progress == 1)
        #expect(timer.minutes == 1)
        #expect(timer.remainingText == "00:00")

        timer.acknowledge()
        #expect(timer == FocusTimer())
        #expect(timer.update(dt: 1) == nil)
    }

    @Test func bigStepFinishesAndClampsAtZero() {
        var timer = FocusTimer()
        timer.start(minutes: 5)
        #expect(timer.update(dt: 10_000) == .finished(minutes: 5))
        #expect(timer.remainingSeconds == 0)
        #expect(timer.progress == 1)
    }

    @Test func cancelOnlyWorksWhileFocusing() {
        var timer = FocusTimer()
        #expect(timer.cancel() == nil)

        timer.start(minutes: 10)
        timer.update(dt: 60)
        #expect(timer.cancel() == .cancelled)
        #expect(timer.phase == .idle)
        #expect(timer.remainingSeconds == 0)
        #expect(timer.progress == 0)
        #expect(timer.update(dt: 1) == nil)

        timer.start(minutes: 1)
        timer.update(dt: 60)
        #expect(timer.phase == .finished)
        #expect(timer.cancel() == nil)
        #expect(timer.phase == .finished)
    }

    @Test func startWhileFocusingRestarts() {
        var timer = FocusTimer()
        timer.start(minutes: 10)
        timer.update(dt: 120)
        #expect(timer.start(minutes: 5) == .started(minutes: 5))
        #expect(timer.phase == .focusing)
        #expect(timer.totalSeconds == 300)
        #expect(timer.remainingSeconds == 300)
        #expect(timer.progress == 0)

        // Starting again after a finish also works, with no acknowledge in between.
        timer.update(dt: 300)
        #expect(timer.phase == .finished)
        #expect(timer.start(minutes: 3) == .started(minutes: 3))
        #expect(timer.phase == .focusing)
        #expect(timer.remainingSeconds == 180)
    }

    @Test func acknowledgeDoesNothingWhileFocusing() {
        var timer = FocusTimer()
        timer.start(minutes: 10)
        timer.update(dt: 30)
        timer.acknowledge()
        #expect(timer.phase == .focusing)
        #expect(timer.remainingSeconds == 570)
    }

    @Test func remainingTextFormatting() {
        var timer = FocusTimer()
        timer.start(minutes: 25)
        #expect(timer.remainingText == "25:00")
        timer.update(dt: 1)
        #expect(timer.remainingText == "24:59")
        // Part seconds round up.
        timer.update(dt: 0.5)
        #expect(timer.remainingText == "24:59")
        timer.update(dt: 0.5)
        #expect(timer.remainingText == "24:58")

        timer.start(minutes: 5)
        #expect(timer.remainingText == "05:00")
        timer.update(dt: 295)
        #expect(timer.remainingText == "00:05")
        timer.update(dt: 4.75)
        #expect(timer.remainingText == "00:01")

        timer.start(minutes: 120)
        #expect(timer.remainingText == "120:00")
    }
}
