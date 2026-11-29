import Foundation

/// How strongly the dog reacts. Stages are entered in this order.
enum EscalationStage: Int, Comparable, CaseIterable, Sendable {
    case calm = 0, notice, stare, bark, close

    static func < (lhs: EscalationStage, rhs: EscalationStage) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Something the app should react to.
enum EscalationEvent: Equatable, Sendable {
    /// Fired once each time a stage is reached.
    case entered(EscalationStage)
    /// Fired once when the user leaves the blocked site.
    case relaxed(from: EscalationStage)
}

/// Turns "seconds spent on a blocked site" into stages. Has no clock of its own: the caller feeds it time.
struct EscalationEngine: Sendable {
    /// When each stage starts.
    var timings: EscalationTimings
    /// When false the `.close` stage is never entered.
    var closeEnabled: Bool
    /// The stage the dog is in now.
    private(set) var stage: EscalationStage = .calm
    /// Seconds spent on the blocked site in a row.
    private(set) var distractedSeconds: Double = 0

    /// Makes an engine that starts calm.
    init(timings: EscalationTimings = EscalationTimings(), closeEnabled: Bool = false) {
        self.timings = timings
        self.closeEnabled = closeEnabled
    }

    /// Advances by `dt` seconds and returns what happened.
    ///
    /// While distracted the timer runs and stages are entered in order. A big `dt` may enter
    /// several stages at once, all reported in order. `.close` is only entered when
    /// `closeEnabled` is true. When `isDistracted` turns false, `.relaxed(from:)` is reported
    /// if the stage was above calm, and the engine goes back to calm and zero.
    mutating func update(isDistracted: Bool, dt: Double) -> [EscalationEvent] {
        guard isDistracted else {
            let events: [EscalationEvent] = stage > .calm ? [.relaxed(from: stage)] : []
            reset()
            return events
        }
        if dt.isFinite, dt > 0 {
            distractedSeconds += dt
        }
        var events: [EscalationEvent] = []
        for next in EscalationStage.allCases where next > stage {
            if next == .close, !closeEnabled { break }
            guard let start = startTime(of: next), distractedSeconds >= start else { break }
            stage = next
            events.append(.entered(next))
        }
        return events
    }

    /// Goes back to calm and zero without reporting anything.
    mutating func reset() {
        stage = .calm
        distractedSeconds = 0
    }

    /// Seconds after which a stage starts. Calm has no start time.
    private func startTime(of stage: EscalationStage) -> Double? {
        switch stage {
        case .calm: return nil
        case .notice: return timings.notice
        case .stare: return timings.stare
        case .bark: return timings.bark
        case .close: return timings.close
        }
    }
}

/// Breaks ("snoozes") the user took today, and the one that is running now.
struct SnoozeState: Codable, Equatable, Sendable {
    /// "yyyy-MM-dd" of the day `usedToday` counts for.
    var day: String = ""
    /// Breaks taken on `day`.
    var usedToday: Int = 0
    /// End of the running break, if any.
    var until: Date? = nil

    /// The "yyyy-MM-dd" key of a date in the given calendar.
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// True while a break is running.
    func isSnoozed(at date: Date) -> Bool {
        guard let until else { return false }
        return date < until
    }

    /// Breaks left today. The count starts over on a new day.
    func remaining(limit: Int, at date: Date, calendar: Calendar) -> Int {
        let used = day == Self.dayKey(date, calendar: calendar) ? usedToday : 0
        return max(0, limit - used)
    }

    /// Starts a break if any are left today.
    ///
    /// Returns false (and changes nothing) when the daily limit is used up.
    mutating func start(minutes: Int, limit: Int, at date: Date, calendar: Calendar) -> Bool {
        guard remaining(limit: limit, at: date, calendar: calendar) > 0 else { return false }
        let today = Self.dayKey(date, calendar: calendar)
        if day != today {
            day = today
            usedToday = 0
        }
        usedToday += 1
        until = date.addingTimeInterval(Double(max(0, minutes)) * 60)
        return true
    }
}
