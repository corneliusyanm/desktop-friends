import Foundation

/// One day of local stats. Nothing here ever leaves the Mac.
struct DayStats: Codable, Equatable, Sendable, Identifiable {
    /// The day as "yyyy-MM-dd" in the local calendar.
    var day: String
    /// Times a blocked site or app was opened during work hours.
    var distractionEvents: Int = 0
    /// Total seconds spent on blocked sites or apps.
    var secondsOnBlocked: Double = 0
    /// Times the dogs had to bark (45 s stage).
    var barks: Int = 0
    /// Completed focus sessions.
    var focusSessions: Int = 0
    /// Total minutes of completed focus sessions.
    var focusMinutes: Double = 0

    var id: String { day }

    /// A day with all counters at zero.
    init(day: String) {
        self.day = day
    }

    private enum CodingKeys: String, CodingKey {
        case day, distractionEvents, secondsOnBlocked, barks, focusSessions, focusMinutes
    }

    /// Reads a day from JSON. Missing keys keep their defaults, so old files still load.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        day = try values.decode(String.self, forKey: .day)
        distractionEvents = try values.decodeIfPresent(Int.self, forKey: .distractionEvents) ?? 0
        secondsOnBlocked = try values.decodeIfPresent(Double.self, forKey: .secondsOnBlocked) ?? 0
        barks = try values.decodeIfPresent(Int.self, forKey: .barks) ?? 0
        focusSessions = try values.decodeIfPresent(Int.self, forKey: .focusSessions) ?? 0
        focusMinutes = try values.decodeIfPresent(Double.self, forKey: .focusMinutes) ?? 0
    }
}

/// Stats kept as one JSON file (array of DayStats, pretty printed, sorted keys) in the app's own folder.
@MainActor
final class StatsStore {
    /// The most days we keep. Older days are dropped.
    static let maxDays = 400
    /// The shortest time between two file writes caused by `addBlockedTime`.
    static let blockedSaveInterval: Double = 30

    /// All days with data, oldest first.
    private(set) var days: [DayStats]

    private let fileURL: URL?
    private let calendar: Calendar
    /// Date of the first `addBlockedTime` call that is not in the file yet.
    private var unsavedBlockedSince: Date?

    /// Opens the store. A nil `fileURL` keeps everything in memory only.
    /// A missing or broken file starts empty.
    init(fileURL: URL?, calendar: Calendar = .current) {
        self.fileURL = fileURL
        self.calendar = calendar
        self.days = Self.load(from: fileURL)
    }

    /// The "yyyy-MM-dd" key of the day that `date` falls on in `calendar`.
    nonisolated static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return pad(parts.year ?? 0, 4) + "-" + pad(parts.month ?? 0, 2) + "-" + pad(parts.day ?? 0, 2)
    }

    /// The stats of the day that `date` falls on. All zeros if nothing was recorded.
    func today(at date: Date = Date()) -> DayStats {
        let key = Self.dayKey(date, calendar: calendar)
        return days.last(where: { $0.day == key }) ?? DayStats(day: key)
    }

    /// Counts one opened blocked site or app. Saves right away.
    func recordDistraction(at date: Date = Date()) {
        change(at: date) { $0.distractionEvents += 1 }
        save()
    }

    /// Counts one bark. Saves right away.
    func recordBark(at date: Date = Date()) {
        change(at: date) { $0.barks += 1 }
        save()
    }

    /// Counts one completed focus session of `minutes`. Saves right away.
    func recordFocusSession(minutes: Double, at date: Date = Date()) {
        let safeMinutes = minutes.isFinite ? max(0, minutes) : 0
        change(at: date) {
            $0.focusSessions += 1
            $0.focusMinutes += safeMinutes
        }
        save()
    }

    /// Adds time spent on a blocked site or app. This is called often, so the file is
    /// written at most once every 30 s (measured with the `date` values). Call `flush()` to force a write.
    func addBlockedTime(_ seconds: Double, at date: Date = Date()) {
        guard seconds.isFinite, seconds > 0 else { return }
        change(at: date) { $0.secondsOnBlocked += seconds }
        guard let since = unsavedBlockedSince else {
            unsavedBlockedSince = date
            return
        }
        let waited = date.timeIntervalSince(since)
        if waited >= Self.blockedSaveInterval {
            save()
        } else if waited < 0 {
            // The clock moved back. Start the wait again from here.
            unsavedBlockedSince = date
        }
    }

    /// Writes the file now.
    func flush() {
        save()
    }

    /// The last `count` days ending at `date`, oldest first, with zero entries for days that have no data.
    func recent(_ count: Int, endingAt date: Date = Date()) -> [DayStats] {
        guard count > 0 else { return [] }
        let byDay = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [DayStats] = []
        result.reserveCapacity(count)
        for back in stride(from: count - 1, through: 0, by: -1) {
            let moment = calendar.date(byAdding: .day, value: -back, to: date)
                ?? date.addingTimeInterval(-86_400 * Double(back))
            let key = Self.dayKey(moment, calendar: calendar)
            result.append(byDay[key] ?? DayStats(day: key))
        }
        return result
    }

    // MARK: - Private

    /// Changes the entry of the day that `date` falls on. Makes the entry if needed.
    private func change(at date: Date, _ body: (inout DayStats) -> Void) {
        let key = Self.dayKey(date, calendar: calendar)
        if let index = days.lastIndex(where: { $0.day == key }) {
            body(&days[index])
            return
        }
        var entry = DayStats(day: key)
        body(&entry)
        // Keys sort like dates, so this keeps the list oldest first.
        let index = days.firstIndex(where: { $0.day > key }) ?? days.endIndex
        days.insert(entry, at: index)
        if days.count > Self.maxDays {
            days.removeFirst(days.count - Self.maxDays)
        }
    }

    /// Writes all days to the file. Write errors are ignored: stats must never break the app.
    private func save() {
        unsavedBlockedSince = nil
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(days)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Ignored on purpose. The next save will try again.
        }
    }

    /// Reads the file. Returns an empty list when the file is missing or broken.
    private static func load(from fileURL: URL?) -> [DayStats] {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let loaded = try? JSONDecoder().decode([DayStats].self, from: data)
        else { return [] }
        var seen = Set<String>()
        let unique = loaded
            .sorted { $0.day < $1.day }
            .filter { seen.insert($0.day).inserted }
        return Array(unique.suffix(maxDays))
    }

    /// The number as text with zeros in front, at least `width` long.
    private nonisolated static func pad(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }
}
