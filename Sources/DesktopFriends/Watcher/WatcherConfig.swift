import Foundation

/// How long the user can stay on a blocked site before each stage starts, in seconds.
struct EscalationTimings: Codable, Equatable, Sendable {
    /// Seconds on a blocked site before the dog notices.
    var notice: Double = 0
    /// Seconds before the dog stares at the user.
    var stare: Double = 15
    /// Seconds before the dog barks.
    var bark: Double = 45
    /// Seconds before the tab is closed. Only used when closing tabs is turned on.
    var close: Double = 90

    enum CodingKeys: String, CodingKey {
        case notice, stare, bark, close
    }
}

extension EscalationTimings {
    /// Reads timings from saved data. A missing key keeps its default.
    init(from decoder: any Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        notice = try values.decodeIfPresent(Double.self, forKey: .notice) ?? notice
        stare = try values.decodeIfPresent(Double.self, forKey: .stare) ?? stare
        bark = try values.decodeIfPresent(Double.self, forKey: .bark) ?? bark
        close = try values.decodeIfPresent(Double.self, forKey: .close) ?? close
    }
}

/// The hours and days when the watcher is on.
struct WorkSchedule: Codable, Equatable, Sendable {
    /// When false the schedule is ignored and the watcher is always on.
    var enabled: Bool = true
    /// Calendar weekday numbers, 1 = Sunday.
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    /// Start of the work time, in minutes after midnight.
    var startMinute: Int = 9 * 60
    /// End of the work time, in minutes after midnight. The end minute itself is outside.
    var endMinute: Int = 18 * 60

    enum CodingKeys: String, CodingKey {
        case enabled, weekdays, startMinute, endMinute
    }

    /// True when `date` is inside the work time.
    ///
    /// A schedule that is not enabled is always active. When start and end are the same,
    /// the whole day counts on the listed weekdays. When the end is before the start the
    /// range runs over midnight, and the part after midnight belongs to the weekday it
    /// started on.
    func isActive(at date: Date, calendar: Calendar) -> Bool {
        guard enabled else { return true }
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = parts.weekday, let hour = parts.hour, let minute = parts.minute else {
            return false
        }
        let now = hour * 60 + minute
        if startMinute == endMinute {
            return weekdays.contains(weekday)
        }
        if startMinute < endMinute {
            return weekdays.contains(weekday) && now >= startMinute && now < endMinute
        }
        // Overnight range, for example 22:00 to 02:00.
        if now >= startMinute {
            return weekdays.contains(weekday)
        }
        if now < endMinute {
            let dayBefore = weekday == 1 ? 7 : weekday - 1
            return weekdays.contains(dayBefore)
        }
        return false
    }
}

extension WorkSchedule {
    /// Reads a schedule from saved data. A missing key keeps its default.
    init(from decoder: any Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        weekdays = try values.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? weekdays
        startMinute = try values.decodeIfPresent(Int.self, forKey: .startMinute) ?? startMinute
        endMinute = try values.decodeIfPresent(Int.self, forKey: .endMinute) ?? endMinute
    }
}

/// All user settings of the focus watcher.
struct WatcherConfig: Codable, Equatable, Sendable {
    /// Main switch. When false nothing is ever blocked.
    var enabled: Bool = true
    /// Sites that count as a distraction. Subdomains are included.
    var blockedDomains: [String] = ["x.com", "twitter.com", "instagram.com", "facebook.com", "tiktok.com", "reddit.com", "youtube.com"]
    /// Bundle identifiers of apps that count as a distraction.
    var blockedApps: [String] = []
    /// Overrides blocks. Each entry is a domain, or a URL prefix when it has a path.
    var allowlist: [String] = []
    /// When the watcher is on.
    var schedule = WorkSchedule()
    /// How fast the dog reacts.
    var timings = EscalationTimings()
    /// When true the last stage closes the tab.
    var closeTabEnabled: Bool = false
    /// Length of one break, in minutes.
    var snoozeMinutes: Int = 5
    /// How many breaks the user can take per day.
    var snoozesPerDay: Int = 3
    /// Bundle identifiers of apps where the dog makes no sound (calls and meetings).
    var quietApps: [String] = ["us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "com.apple.FaceTime"]
    /// Sites where the dog makes no sound.
    var quietDomains: [String] = ["meet.google.com"]
    /// Quiet mode turned on by hand.
    var manualQuiet: Bool = false

    enum CodingKeys: String, CodingKey {
        case enabled, blockedDomains, blockedApps, allowlist, schedule, timings
        case closeTabEnabled, snoozeMinutes, snoozesPerDay, quietApps, quietDomains, manualQuiet
    }

    /// A config with all defaults.
    init() {}

    /// Reads a config from saved data. A missing key keeps its default, so older files still load.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        blockedDomains = try values.decodeIfPresent([String].self, forKey: .blockedDomains) ?? blockedDomains
        blockedApps = try values.decodeIfPresent([String].self, forKey: .blockedApps) ?? blockedApps
        allowlist = try values.decodeIfPresent([String].self, forKey: .allowlist) ?? allowlist
        schedule = try values.decodeIfPresent(WorkSchedule.self, forKey: .schedule) ?? schedule
        timings = try values.decodeIfPresent(EscalationTimings.self, forKey: .timings) ?? timings
        closeTabEnabled = try values.decodeIfPresent(Bool.self, forKey: .closeTabEnabled) ?? closeTabEnabled
        snoozeMinutes = try values.decodeIfPresent(Int.self, forKey: .snoozeMinutes) ?? snoozeMinutes
        snoozesPerDay = try values.decodeIfPresent(Int.self, forKey: .snoozesPerDay) ?? snoozesPerDay
        quietApps = try values.decodeIfPresent([String].self, forKey: .quietApps) ?? quietApps
        quietDomains = try values.decodeIfPresent([String].self, forKey: .quietDomains) ?? quietDomains
        manualQuiet = try values.decodeIfPresent(Bool.self, forKey: .manualQuiet) ?? manualQuiet
    }
}
