import Foundation

/// How the mouth looks at one moment, laid over whatever clip plays.
struct MouthPose: Equatable, Sendable {
    /// Jaw open, 0...1.
    var jaw: Float = 0
    /// Tongue out, 0...1: its base, and its tip, which follows a little later.
    var tongue: Float = 0
    var tip: Float = 0
    /// Extra jaw opening of this breath, about -1...1, and what of it has reached the tip.
    var breath: Float = 0
    var wave: Float = 0
    /// The tongue hangs to one side (radians, + to the dog's right).
    var side: Float = 0
    /// Tip curled up: 1 while licking the nose.
    var curl: Float = 0
    /// The breath as belly and head feel it, a little later than the jaw.
    var body: Float = 0
}

/// When a dog's mouth is open with the tongue out, and how the tongue moves. Kept apart from the
/// movement clips, so it never repeats in step with them.
///
/// When: every stretch has its own random length (each dog has its own range), there are short stops to
/// swallow, the odd lick, and a dog that just ran pants more until it has cooled down.
/// How: breaths come in groups of similar ones that slowly get quicker or calmer, breathing in is
/// quicker than out, the tip trails behind the jaw, belly and head breathe along, and the tongue hangs
/// like a weight: it swings when the head tilts and often lolls to one side for a while. Sometimes the
/// dog holds still for a moment, as if it heard something.
struct PantRhythm {
    private(set) var pose = MouthPose()
    /// 0 = cool, 1 = out of breath.
    private(set) var warmth: Double = 0

    /// Shortest and longest stretch with the tongue out, in seconds.
    let seconds: ClosedRange<Double>

    private var open = false
    private var left: Double
    private var pause: Double = 0
    private var nextPause: Double = 5
    private var lick: Double = 0
    private var lickSide: Double = 1
    private var nextLick: Double
    private var lastShare: Double = 0

    private var jaw: Double = 0, jawSpeed: Double = 0, softness: Double = 0.3
    private var base: Double = 0, tip: Double = 0
    private var depth: Double = 0.85, depthGoal: Double = 0.85, depthLeft: Double = 3

    /// The current breath: how far through it is, its length, how deep it goes.
    private var through: Double = 0, length: Double = 0.38, size: Double = 0.7, hold: Double = 0
    /// The group it belongs to: breaths left, and the speed and depth the group glides toward.
    private var groupLeft = 0, tempo: Double = 2.5, tempoGoal: Double = 2.5, groupSize: Double = 0.7, sizeGoal: Double = 0.7
    private var still: Double = 0, nextStill: Double = 14
    private var wave: Double = 0, trunk: Double = 0

    private var lean: Double = 0, leanLeft: Double = 0
    private var swing: Double = 0, swingSpeed: Double = 0
    private var clock: Double = 0
    private var rng: SeededRandom

    init(seed: UInt64, seconds: ClosedRange<Double> = 1...20) {
        rng = SeededRandom(seed: seed ^ 0x7061_6e74)
        self.seconds = seconds
        left = rng.uniform(2...25)
        nextLick = rng.uniform(15...120)
        clock = rng.uniform(0...100)
    }

    /// - share: how much of the time this dog pants in what it is doing now (0 = keep the mouth shut).
    /// - effort: how fast it gets warm now (1 = running).
    /// - headRoll: how far the head is tilted to the dog's right (radians); the tongue hangs down.
    mutating func update(dt: Double, share wanted: Double, effort: Double, headRoll: Double = 0) {
        warmth = effort > 0 ? min(1, warmth + dt * effort / 5) : warmth * exp(-dt / 40)
        decide(dt: dt, share: wanted <= 0 ? 0 : min(0.95, wanted + warmth * 0.75))
        breathe(dt: dt)
        moveMouth(dt: dt, headRoll: headRoll)
    }

    // MARK: When

    private mutating func decide(dt: Double, share: Double) {
        defer { lastShare = share }
        guard share > 0 else {
            open = false
            lick = 0
            left = max(left, 1.5)
            return
        }
        // A real change of mood (sat down to smile, just stopped running) may start it early.
        if share > lastShare + 0.25, !open, rng.chance(0.7) || warmth > 0.4 { left = min(left, rng.uniform(0.4...4)) }
        left -= dt
        if left <= 0 {
            open.toggle()
            softness = rng.uniform(0.22...0.5)
            if open {
                left = stretch() * (1 + warmth)
                nextPause = rng.uniform(4...26)
                pickLean()
            } else {
                // Shut for as long as it takes to end up near the share, by chance shorter or longer.
                left = max(0.8, meanStretch * (1 - share) / share * -log(rng.uniform(0.03...0.99)))
                if rng.chance(0.35) { startLick() }
            }
        }
        if open {
            nextPause -= dt
            if nextPause <= 0 {
                pause = rng.uniform(0.5...1.8)
                nextPause = pause + rng.uniform(5...30)
            }
            depthLeft -= dt
            if depthLeft <= 0 {
                depthGoal = rng.uniform(0.68...1)
                depthLeft = rng.uniform(1.5...8)
            }
        } else if lick <= 0 {
            nextLick -= dt
            if nextLick <= 0 {
                startLick()
                nextLick = rng.uniform(25...200)
            }
        }
    }

    /// Any length in the dog's range; short ones are as likely as long ones (even on a log scale).
    private mutating func stretch() -> Double {
        exp(rng.uniform(log(seconds.lowerBound)...log(seconds.upperBound)))
    }

    private var meanStretch: Double {
        (seconds.upperBound - seconds.lowerBound) / log(seconds.upperBound / seconds.lowerBound)
    }

    private mutating func startLick() {
        lick = Self.lickLength
        lickSide = rng.chance(0.5) ? 1 : -1
    }

    private static let lickLength = 0.62

    /// Often the tongue lolls to one side for a while.
    private mutating func pickLean() {
        lean = rng.chance(0.4) ? rng.uniform(-0.06...0.06) : rng.uniform(0.12...0.36) * (rng.chance(0.5) ? 1 : -1)
        leanLeft = rng.uniform(3...16)
    }

    // MARK: How

    /// One breath after another, each with its own length and depth. In is quicker than out.
    private mutating func breathe(dt: Double) {
        clock += dt
        still = max(0, still - dt)
        if open {
            nextStill -= dt
            if nextStill <= 0 {
                still = rng.uniform(0.4...1.2)
                nextStill = rng.uniform(9...45)
                hold = max(hold, still)
            }
        }
        if hold > 0 {
            hold -= dt
            return
        }
        through += dt / length
        guard through >= 1 else { return }
        through -= 1
        groupLeft -= 1
        if groupLeft <= 0 {
            groupLeft = Int(rng.uniform(5...12.9))
            tempoGoal = rng.uniform(1.8...3.1) * (1 + 0.35 * warmth)
            sizeGoal = rng.uniform(0.4...1)
            if rng.chance(0.4) { hold = rng.uniform(0.1...0.45) }  // a small stop between groups
        }
        tempo += (tempoGoal - tempo) * 0.3
        groupSize += (sizeGoal - groupSize) * 0.35
        length = rng.uniform(0.92...1.08) / tempo
        size = groupSize * rng.uniform(0.9...1.1)
        if rng.chance(0.03) { size = 1.35; length *= 1.6 }  // a deep one
    }

    /// Where the breath is: rises in the first 36%, then sinks more slowly.
    private var breath: Double {
        let rise = 0.36
        return size * (through < rise ? 0.5 - 0.5 * cos(.pi * through / rise) : 0.5 + 0.5 * cos(.pi * (through - rise) / (1 - rise)))
    }

    private mutating func moveMouth(dt: Double, headRoll: Double) {
        pause = max(0, pause - dt)
        lick = max(0, lick - dt)
        depth += (depthGoal - depth) * min(1, dt * 1.6)
        let panting = open && pause <= 0
        let licked = lick > 0 ? 1 - lick / Self.lickLength : 0  // 0...1 through a lick

        // The jaw moves like something with weight: it speeds up, arrives and settles.
        let wanted = panting ? depth * (still > 0 ? 0.8 : 1) : lick > 0 ? 0.42 : 0
        // It waits for the tongue before it shuts.
        let goal = tip > 0.35 ? max(wanted, 0.5) : wanted
        let pull = 1 / max(softness * (goal > jaw ? 0.34 : 0.30), 0.05)
        jawSpeed += ((goal - jaw) * pull * pull - jawSpeed * 1.7 * pull) * dt
        jaw += jawSpeed * dt
        if jaw < 0 { jaw = 0; jawSpeed = max(0, jawSpeed) }

        // Out: base first, the tip rolls out after it. In: the tip goes first. Only with the mouth open
        // far enough, or it would go through the lip.
        let out = lick > 0 ? (licked > 0.12 && licked < 0.78) : panting && jaw > 0.5
        let baseGoal = out ? 1.0 : tip > 0.55 ? base : 0
        let tipGoal = out ? (base > 0.25 ? 1.0 : 0) : 0
        base += (baseGoal - base) * min(1, dt * (out ? 13 : 11))
        tip += (tipGoal - tip) * min(1, dt * (lick > 0 ? 22 : out ? 13 : 10))

        // The tip feels each breath a moment later than the jaw, less so when it breathes fast; belly and
        // head later still.
        let lag = min(max(0.15 - 0.032 * tempo, 0.04), 0.11)
        wave += (breath - wave) * min(1, dt / lag)
        trunk += (breath - trunk) * min(1, dt * 8)

        // It hangs from the mouth: toward the floor when the head tilts, with some swing, plus its lean.
        leanLeft -= dt
        if leanLeft <= 0 { pickLean() }
        let drift = 0.035 * sin(clock * 1.13) + 0.025 * sin(clock * 0.47 + 2)
        let rest = lean - headRoll * 0.85 + drift + (breath - 0.4) * 0.10 * (lean >= 0 ? 1 : -1)
        let w = 2 * Double.pi * 1.7
        swingSpeed += ((rest - swing) * w * w - swingSpeed * 2 * 0.32 * w) * dt
        swing += swingSpeed * dt
        swing = min(max(swing, -0.7), 0.7)

        let curl = lick > 0 ? sin(min(max((licked - 0.10) / 0.72, 0), 1) * .pi) : 0
        pose = MouthPose(
            jaw: Float(min(jaw, 1.06)), tongue: Float(base < 0.004 ? 0 : base), tip: Float(tip < 0.004 ? 0 : tip),
            // Shallow breaths hardly move the jaw: it stays open.
            breath: Float((breath - 0.4 * size) * (0.25 + 0.75 * min(size, 1)) * min(jaw * 1.4, 1)), wave: Float((wave - 0.4 * size) * tip),
            side: Float(lick > 0 ? lickSide * 0.5 * cos(licked * .pi) : swing), curl: Float(curl), body: Float((trunk - 0.4 * size) * min(jaw * 1.4, 1)))
        if pose.jaw < 0.004 { pose.jaw = 0 }
    }
}
