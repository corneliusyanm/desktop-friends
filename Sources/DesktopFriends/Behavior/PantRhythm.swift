import Foundation

/// When a dog's mouth is open with the tongue out. Kept apart from the movement clips, so it never
/// repeats in step with them: every stretch has its own random length, there are short pauses to
/// swallow, the odd quick lick, and a dog that just ran pants more until it has cooled down.
struct PantRhythm {
    /// What the face shows now, 0...1: jaw open, tongue out (it follows the jaw a little later).
    private(set) var jaw: Double = 0
    private(set) var tongue: Double = 0
    /// Position in the panting beat (0 ..< 1).
    private(set) var phase: Double = 0
    /// 0 = cool, 1 = out of breath.
    private(set) var warmth: Double = 0

    private var open = false
    private var left: Double
    private var pause: Double = 0
    private var nextPause: Double = 5
    private var depth: Double = 0.9, depthGoal: Double = 0.9, depthLeft: Double = 3
    private var beat: Double = 2.7
    private var softness: Double = 0.35
    private var lick: Double = 0
    private var nextLick: Double
    private var lastShare: Double = 0
    private var rng: SeededRandom

    init(seed: UInt64) {
        rng = SeededRandom(seed: seed ^ 0x7061_6e74)
        left = rng.uniform(2...25)
        nextLick = rng.uniform(15...120)
    }

    /// - share: how much of the time this dog pants in what it is doing now (0 = keep the mouth shut).
    /// - effort: how fast it gets warm now (1 = running).
    mutating func update(dt: Double, share wanted: Double, effort: Double) {
        warmth = effort > 0 ? min(1, warmth + dt * effort / 5) : warmth * exp(-dt / 40)
        let share = wanted <= 0 ? 0 : min(0.95, wanted + warmth * 0.75)

        if share <= 0 {
            open = false
            lick = 0
            left = max(left, 1.5)
        } else {
            // A real change of mood (sat down to smile, just stopped running) may start it early.
            if share > lastShare + 0.25, !open, rng.chance(0.7) { left = min(left, rng.uniform(0.4...4)) }
            left -= dt
            if left <= 0 {
                open.toggle()
                softness = rng.uniform(0.16...0.5)
                let stretch = (5 + 16 * share) * long()
                left = open ? stretch : (5 + 16 * share) * (1 - share) / share * long()
                nextPause = rng.uniform(3...12)
                if !open, rng.chance(0.35) { lick = 0.42 }
            }
        }
        lastShare = share

        if open {
            nextPause -= dt
            if nextPause <= 0 {
                pause = rng.uniform(0.5...2.2)
                nextPause = pause + rng.uniform(3...16)
            }
            depthLeft -= dt
            if depthLeft <= 0 {
                depthGoal = rng.uniform(0.66...1)
                depthLeft = rng.uniform(1.5...7)
                beat = rng.uniform(2.1...3.1) * (1 + 0.35 * warmth)
            }
        } else if share > 0, lick <= 0 {
            nextLick -= dt
            if nextLick <= 0 {
                lick = 0.42
                nextLick = rng.uniform(25...200)
            }
        }
        pause = max(0, pause - dt)
        lick = max(0, lick - dt)
        depth += (depthGoal - depth) * min(1, dt * 1.6)

        let goal = open && pause <= 0 ? depth : lick > 0 ? 0.42 : 0
        jaw += (goal - jaw) * min(1, dt / max(softness * (goal > jaw ? 0.55 : 0.4), 0.02))
        // The tongue comes out once the mouth is open, and is back in before it closes. It is either
        // in or out: half way it would stick through the lower lip.
        let out: Double = lick > 0 ? (lick > 0.12 && lick < 0.34 ? 1 : 0) : jaw > (tongue > 0.5 ? 0.38 : 0.5) ? 1 : 0
        tongue += min(max(out - tongue, -dt * 9), dt * 9)
        phase = (phase + dt * beat).truncatingRemainder(dividingBy: 1)
        if jaw < 0.005 { jaw = 0 }
        if tongue < 0.005 { tongue = 0 }
    }

    /// A factor around 1 with a long tail: mostly short, sometimes much longer.
    private mutating func long() -> Double {
        let u = rng.uniform(0.02...0.98)
        return min(max(-log(1 - u) * 0.85 + 0.15, 0.2), 3.2)
    }
}
