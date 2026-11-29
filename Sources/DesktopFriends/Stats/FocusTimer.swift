import Foundation

/// Focus session countdown as plain logic (no clock of its own).
/// The owner calls `update(dt:)` with the time that passed.
struct FocusTimer: Equatable, Sendable {
    /// Where the timer is right now.
    enum Phase: Equatable, Sendable {
        case idle, focusing, finished
    }

    /// Something that happened, for the owner to react to.
    enum Event: Equatable, Sendable {
        case started(minutes: Int)
        case finished(minutes: Int)
        case cancelled
    }

    /// The current phase.
    private(set) var phase: Phase = .idle
    /// Full length of the session in seconds (0 when idle).
    private(set) var totalSeconds: Double = 0
    /// Seconds left in the session (0 when idle or finished).
    private(set) var remainingSeconds: Double = 0

    /// Full length of the session in whole minutes.
    var minutes: Int { Int((totalSeconds / 60).rounded()) }

    /// 0...1 progress of the running session (0 when idle).
    var progress: Double {
        switch phase {
        case .idle:
            return 0
        case .finished:
            return 1
        case .focusing:
            guard totalSeconds > 0 else { return 0 }
            return min(1, max(0, 1 - remainingSeconds / totalSeconds))
        }
    }

    /// "24:59" style text of the time left. Part seconds round up, so "00:00" only shows at the end.
    var remainingText: String {
        let whole = Int(max(0, remainingSeconds).rounded(.up))
        return Self.twoDigits(whole / 60) + ":" + Self.twoDigits(whole % 60)
    }

    /// Starts a session of `minutes` (at least 1). Restarts if already focusing.
    @discardableResult
    mutating func start(minutes: Int) -> Event {
        let length = max(1, minutes)
        phase = .focusing
        totalSeconds = Double(length) * 60
        remainingSeconds = totalSeconds
        return .started(minutes: length)
    }

    /// Stops the running session. Returns nil when not focusing.
    @discardableResult
    mutating func cancel() -> Event? {
        guard phase == .focusing else { return nil }
        reset()
        return .cancelled
    }

    /// Counts down. Returns .finished(minutes:) exactly once when the time runs out (phase becomes .finished).
    @discardableResult
    mutating func update(dt: Double) -> Event? {
        guard phase == .focusing, dt.isFinite, dt > 0 else { return nil }
        remainingSeconds -= dt
        guard remainingSeconds <= 0 else { return nil }
        remainingSeconds = 0
        phase = .finished
        return .finished(minutes: minutes)
    }

    /// Back to idle after the finish was shown. Does nothing in other phases.
    mutating func acknowledge() {
        guard phase == .finished else { return }
        reset()
    }

    private mutating func reset() {
        phase = .idle
        totalSeconds = 0
        remainingSeconds = 0
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
