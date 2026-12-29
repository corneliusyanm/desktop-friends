import Foundation

/// Everything a dog can be doing.
enum DogState: String, CaseIterable, Sendable {
    case idle, wander, run, sit, lie, sleep, lookAtCursor, happy, bark, alert, dragged, falling
}

/// Things that happen to a dog from outside.
enum DogEvent: Equatable, Sendable {
    /// The cursor came near (true) or left (false).
    case cursorNear(Bool)
    /// The cursor is right over the dog: it always looks.
    case hovered
    case clicked
    case doubleClicked
    case petted
    case dragStarted
    /// Let go after a drag, `height` meters above the ground.
    case dropped(height: Float)
    /// The distraction watcher wants attention (true) or calmed down (false).
    case alert(Bool)
    /// Another dog barks; join in.
    case bark
    case wake
    /// Watcher, second step: walk to `atX`, sit there and stare.
    case stare(atX: Float)
    /// Run over to `atX` and be happy (return greeting, treats).
    case greet(atX: Float)
    /// Focus session: lie down and sleep until `.wake`.
    case nap
    /// A treat landed at `atX`: run there and eat it.
    case treat(atX: Float)
}

/// What the world looks like this moment, as far as one dog cares.
struct DogContext: Equatable, Sendable {
    /// Where the dog may stand on its strip, in meters.
    var walkable: ClosedRange<Float>
    /// Local time of day in hours, 0 ..< 24.
    var hour: Double = 12
    /// The dog may walk past the left or right end (another display continues there).
    var exitLeft = false
    var exitRight = false
    /// How far past the end (meters) a dog walks before it changes display. More than zero when
    /// the next display is not really beside this one, so the dog walks fully out of view first.
    var leaveLeft: Float = 0
    var leaveRight: Float = 0
    /// Where the other dogs on this strip stand.
    var others: [Float] = []
    /// The cursor's x while it is near this strip.
    var cursorX: Float?
    /// Where other dogs are lying or sleeping (good spots for a nap side by side).
    var resting: [Float] = []
}

/// What the rest of the app should show for a dog, derived from its behavior.
struct DogLook: Equatable, Sendable {
    /// pet.json state to play ("idle", "walk", "sit", ...).
    var animation: String
    /// Look at the cursor or at the viewer, or straight ahead.
    var attention: Attention
    /// 0 = side on, 1 = turned toward the viewer by the usual amount.
    var faceViewer: Float
    /// Tail wag strength 0...1 (also sets the speed).
    var wag: Float
    /// Frames per second this moment needs. 0 means nothing moves.
    var framesPerSecond: Int
    /// Ears perked (watching you on a blocked site).
    var earsUp = false

    enum Attention: Equatable, Sendable {
        case none, cursor, viewer
    }
}

/// One dog's behavior as plain logic: no rendering, no wall clock, seeded random numbers,
/// so every transition can be unit tested. The controller feeds it time and events and
/// reads back its position and `look`.
struct DogBehavior {
    struct Speeds: Equatable, Sendable {
        var walk: Float
        var run: Float
    }

    let personality: PetDefinition.Personality
    let speeds: Speeds

    private(set) var state: DogState = .idle
    private(set) var timeInState: Double = 0
    private(set) var stateLength: Double = 3
    /// Position along the strip in meters, and height above the ground.
    private(set) var x: Float
    private(set) var height: Float = 0
    private(set) var targetX: Float?
    private(set) var facingRight = true
    /// 1 = fully rested, 0 = exhausted. Drains while awake, refills while sleeping.
    private(set) var energy: Double = 1
    /// Seconds since anyone clicked, petted or dragged this dog.
    private(set) var secondsSinceInteraction: Double = 0
    /// Which idle animation the current idle uses (idle, lookAround, sniff).
    private(set) var idleVariant = "idle"
    /// 0...1. Petting raises it; it drifts back to 0.5. Happier dogs wag more.
    private(set) var happiness: Double = 0.5

    private var verticalSpeed: Float = 0
    private var cursorIsNear = false
    private var cursorLeftAt: Double?
    private var postureBeforeLook: DogState = .idle
    private var alertActive = false
    private var watchingViewer = false
    private var landed = false
    /// This time it does its own little thing while sitting.
    private var doingHabit = false
    /// Sitting and staring (watcher step two), not just standing alert.
    private var staring = false
    /// What to do on reaching the walk target, when it is not the usual idle or sit.
    private var arrival: DogState?
    /// Face this way and sniff on arrival (visiting another dog).
    private var visitFacing: Bool?
    private var napping = false
    private var eatOnArrival = false
    /// Seconds until a cursor that is merely near can catch this dog's eye again.
    private var lookCooldown: Double = 0
    private var eating = false
    private var rng: SeededRandom

    init(personality: PetDefinition.Personality, speeds: Speeds, x: Float = 0, seed: UInt64) {
        self.personality = personality
        self.speeds = speeds
        self.x = x
        rng = SeededRandom(seed: seed)
        stateLength = rng.uniform(2...4)
    }

    // MARK: Events

    mutating func handle(_ event: DogEvent, context: DogContext) {
        switch event {
        case .cursorNear(let near):
            cursorIsNear = near
            if near {
                cursorLeftAt = nil
                let calm: [DogState] = [.idle, .wander, .sit, .lie]
                if calm.contains(state), lookCooldown <= 0, rng.chance(0.3 + personality.curiosity * 0.7) {
                    postureBeforeLook = state == .wander ? .idle : state
                    enter(.lookAtCursor, length: rng.uniform(5...10), context: context)
                }
            } else if state == .lookAtCursor {
                cursorLeftAt = timeInState
            }
        case .hovered:
            cursorIsNear = true
            cursorLeftAt = nil
            if [.idle, .wander, .sit, .lie].contains(state) {
                postureBeforeLook = state == .wander ? .idle : state
                enter(.lookAtCursor, length: rng.uniform(6...12), context: context)
            }
        case .clicked:
            interacted()
            if state == .sleep || state == .lie {
                enter(.idle, context: context)
            } else if ![.dragged, .falling, .alert].contains(state) {
                watchingViewer = true
                enter(.sit, length: rng.uniform(4...7), context: context)
            }
        case .doubleClicked:
            interacted()
            if ![.dragged, .falling].contains(state) { enter(.bark, context: context) }
        case .petted:
            interacted()
            happiness = min(1, happiness + 0.06 + 0.12 * personality.affection)
            if state == .happy {
                timeInState = 0  // keep being happy while the petting goes on
            } else if ![.dragged, .falling].contains(state) {
                enter(.happy, context: context)
            }
        case .dragStarted:
            interacted()
            enter(.dragged, length: .infinity, context: context)
        case .dropped(let dropHeight):
            height = max(0, dropHeight)
            verticalSpeed = 0
            enter(.falling, length: .infinity, context: context)
        case .alert(let on):
            let was = alertActive
            alertActive = on
            if on, ![.dragged, .falling].contains(state) {
                enter(.alert, length: .infinity, context: context)
            } else if !on {
                staring = false
                if was, [.alert, .bark, .wander].contains(state) { enter(.happy, context: context) }
            }
        case .stare(let atX):
            guard ![.dragged, .falling].contains(state) else { break }
            alertActive = true
            staring = true
            walk(to: atX, then: .alert, running: false, context: context)
        case .greet(let atX):
            guard ![.dragged, .falling].contains(state), !alertActive else { break }
            napping = false
            walk(to: atX, then: .happy, running: true, context: context)
        case .treat(let atX):
            guard ![.dragged, .falling].contains(state), !alertActive else { break }
            napping = false
            // Stop just short, so the head ends up over the treat.
            walk(to: atX + (x < atX ? -0.25 : 0.25), then: .happy, running: true, context: context)
            eatOnArrival = true
        case .nap:
            napping = true
            if ![.dragged, .falling, .sleep, .lie].contains(state) { enter(.lie, length: 3, context: context) }
        case .bark:
            if ![.dragged, .falling, .sleep].contains(state) { enter(.bark, context: context) }
        case .wake:
            napping = false
            if state == .sleep || state == .lie { enter(.idle, context: context) }
        }
    }

    // MARK: Time

    mutating func update(dt: Double, context: DogContext) {
        timeInState += dt
        secondsSinceInteraction += dt
        updateEnergy(dt: dt, context: context)
        happiness += (0.5 - happiness) * min(1, dt / 600)
        lookCooldown = max(0, lookCooldown - dt)

        switch state {
        case .wander, .run:
            move(dt: dt, context: context)
        case .falling:
            // Slower than real gravity, with a top speed, so a drop from high up stays gentle.
            verticalSpeed = max(verticalSpeed - 6 * Float(dt), -2.6)
            height += verticalSpeed * Float(dt)
            if height <= 0 {
                height = 0
                verticalSpeed = 0
                enter(.idle, length: 3, context: context)
                landed = true  // bends its legs, then stands up again
            }
        case .dragged:
            break
        case .alert:
            if !alertActive { enter(.idle, context: context) }
        case .lookAtCursor:
            // Ends when the cursor has been gone for a moment, or after a while even if it
            // stays (a cursor parked near the Dock must not freeze the dog).
            if let left = cursorLeftAt, timeInState - left > 1.5 {
                enter(postureBeforeLook == .idle ? .idle : postureBeforeLook, context: context)
            } else if timeInState >= stateLength {
                lookCooldown = 30
                enter(postureBeforeLook == .idle ? .idle : postureBeforeLook, context: context)
            }
        case .idle, .sit, .lie, .sleep, .happy, .bark:
            // Too close to another dog while standing or sitting: step aside. (A dog that is
            // lying down stays put; the other one moves.)
            if state == .idle || state == .sit, !watchingViewer,
               let other = context.others.first(where: { abs($0 - x) < 0.55 }) {
                let spot = min(max(x + (x >= other ? 0.7 : -0.7), context.walkable.lowerBound), context.walkable.upperBound)
                if abs(spot - x) > 0.1, abs(spot - other) > abs(x - other) {
                    walk(to: spot, then: .idle, running: false, context: context)
                    break
                }
            }
            if timeInState >= stateLength {
                let before = state
                let chosen = next(context: context)
                // next() may have started a walk itself (visits); then there is nothing to enter.
                if state != before { break }
                // Sometimes walk over and lie down next to a dog that is already resting.
                if chosen == .lie, !napping, let buddy = context.resting.first(where: { abs($0 - x) > 0.8 }), rng.chance(0.5) {
                    walk(to: buddy + (x < buddy ? -0.62 : 0.62), then: .lie, running: false, context: context)
                } else {
                    enter(chosen, context: context)
                }
            }
        }
        x = min(max(x, context.walkable.lowerBound - (context.exitLeft ? 5 : 0)),
                context.walkable.upperBound + (context.exitRight ? 5 : 0))
    }

    /// The controller moved the dog (while it is dragged).
    mutating func place(x newX: Float, height newHeight: Float? = nil) {
        x = newX
        if let newHeight { height = newHeight }
    }

    /// Shifts the dog and its walk target together (used when it moves to another display).
    mutating func shift(by dx: Float) {
        x += dx
        targetX = targetX.map { $0 + dx }
    }

    /// Jumps straight into a state (measurements and tests).
    mutating func force(_ forced: DogState, context: DogContext = DogContext(walkable: -3...3)) {
        enter(forced, length: forced == .wander || forced == .run ? nil : .infinity, context: context)
    }

    // MARK: What it looks like

    var look: DogLook {
        let fast = 30, calm = 15
        switch state {
        case .idle:
            if landed, timeInState < 0.8 {
                return DogLook(animation: "land", attention: .none, faceViewer: 0.6, wag: 0.3, framesPerSecond: fast)
            }
            return DogLook(animation: idleVariant, attention: .none, faceViewer: 0.6,
                           wag: Float(0.1 + happiness * 0.3), framesPerSecond: calm)
        case .wander:
            return DogLook(animation: "walk", attention: .none, faceViewer: 0, wag: 0.3, framesPerSecond: fast)
        case .run:
            return DogLook(animation: "run", attention: .none, faceViewer: 0, wag: 0.6, framesPerSecond: fast)
        case .sit:
            if doingHabit, !watchingViewer {
                return DogLook(animation: "sitHabit", attention: .none, faceViewer: 0.6, wag: 0.05, framesPerSecond: calm)
            }
            return DogLook(animation: "sit", attention: watchingViewer ? .viewer : .none,
                           faceViewer: watchingViewer ? 1 : 0.6, wag: watchingViewer ? 0.5 : 0.2, framesPerSecond: calm)
        case .lie:
            return DogLook(animation: "lie", attention: .none, faceViewer: 0.5, wag: 0.1, framesPerSecond: 10)
        case .sleep:
            return DogLook(animation: "sleep", attention: .none, faceViewer: 0.5, wag: 0, framesPerSecond: 6)
        case .lookAtCursor:
            let posture = postureBeforeLook == .sit ? "sit" : postureBeforeLook == .lie ? "lie" : "idle"
            return DogLook(animation: posture, attention: .cursor, faceViewer: 0.6, wag: 0.5, framesPerSecond: fast)
        case .happy:
            if eating {
                return DogLook(animation: "eat", attention: .none, faceViewer: 0.2, wag: 0.9, framesPerSecond: fast)
            }
            return DogLook(animation: "happy", attention: .viewer, faceViewer: 1, wag: 1, framesPerSecond: fast)
        case .bark:
            return DogLook(animation: "bark", attention: .viewer, faceViewer: 1, wag: 0.4, framesPerSecond: fast)
        case .alert:
            return DogLook(animation: staring ? "sit" : "alert", attention: .viewer, faceViewer: 1, wag: 0,
                           framesPerSecond: calm, earsUp: true)
        case .dragged:
            return DogLook(animation: "dragged", attention: .viewer, faceViewer: 1, wag: 0.4, framesPerSecond: fast)
        case .falling:
            return DogLook(animation: "falling", attention: .none, faceViewer: 0.6, wag: 0.2, framesPerSecond: fast)
        }
    }

    // MARK: Inside

    private mutating func interacted() {
        secondsSinceInteraction = 0
    }

    /// Heads for a spot, then enters `then` (kept clear of the strip ends).
    private mutating func walk(to target: Float, then: DogState, running: Bool, context: DogContext) {
        enter(running ? .run : .wander, context: context)
        arrival = then
        targetX = min(max(target, context.walkable.lowerBound), context.walkable.upperBound)
        if let targetX { facingRight = targetX >= x }
    }

    private mutating func enter(_ next: DogState, length: Double? = nil, context: DogContext) {
        if next != .sit { watchingViewer = false }
        if next != .wander, next != .run {
            arrival = nil
            visitFacing = nil
            eatOnArrival = false
        }
        eating = false
        landed = false
        doingHabit = next == .sit && personality.sitHabit > 0 && !alertActive && rng.chance(personality.sitHabit)
        if next != .lookAtCursor { cursorLeftAt = nil }
        state = next
        timeInState = 0
        targetX = nil
        stateLength = length ?? defaultLength(for: next, context: context)
        switch next {
        case .wander: targetX = pickTarget(distance: Float(0.6 + personality.roaming * 5.4), context: context)
        case .run: targetX = pickTarget(distance: Float(2 + personality.roaming * 4), context: context)
        case .idle:
            let roll = rng.uniform(0...1)
            idleVariant = roll < 0.6 ? "idle" : roll < 0.85 ? "lookAround" : "sniff"
        default: break
        }
        if let targetX { facingRight = targetX >= x }
    }

    private mutating func defaultLength(for state: DogState, context: DogContext) -> Double {
        let night = Self.isNight(context.hour)
        switch state {
        case .idle: return rng.uniform(3...8)
        case .sit: return rng.uniform(6...15)
        case .lie: return rng.uniform(12...30)
        case .sleep:
            if napping { return .infinity }
            let base = rng.uniform(40...150) * (0.6 + personality.sleepiness * 0.8)
            return night ? base * 2.5 : base
        case .happy: return 2.2
        case .bark: return 1.2
        default: return .infinity
        }
    }

    /// The next thing to do when the current state runs out.
    private mutating func next(context: DogContext) -> DogState {
        if napping { return state == .lie ? .sleep : .lie }
        if alertActive, state == .bark { return .alert }
        let tired = energy < 0.3
        switch state {
        case .sit:
            return rng.chance(0.35 + personality.restfulness * 0.3 + (tired ? 0.3 : 0)) ? .lie : .idle
        case .lie:
            return (tired || Self.isNight(context.hour)) && rng.chance(0.7) ? .sleep : (rng.chance(0.5) ? .sit : .idle)
        case .sleep, .happy, .bark:
            return .idle
        default:
            if tired { return rng.chance(0.6) ? .lie : .sit }
            // Affectionate dogs come over to the cursor; any dog sometimes visits another.
            if let cursor = context.cursorX, abs(cursor - x) > 0.5, rng.chance(personality.affection * 0.6) {
                walk(to: cursor + (cursor > x ? -0.3 : 0.3), then: .idle, running: false, context: context)
                return state
            }
            if let other = context.others.min(by: { abs($0 - x) < abs($1 - x) }), abs(other - x) > 0.7, rng.chance(0.12) {
                let fromLeft = x < other
                walk(to: other + (fromLeft ? -0.62 : 0.62), then: .idle, running: false, context: context)
                visitFacing = fromLeft
                return state
            }
            let rest = personality.restfulness
            return rng.pick([
                (.wander, 0.45 + personality.roaming * 0.25),
                (.run, personality.zoomies * 0.5),
                (.sit, 0.10 + rest * 0.25),
                (.lie, 0.04 + rest * 0.12),
                (.idle, 0.12),
            ])
        }
    }

    private mutating func move(dt: Double, context: DogContext) {
        guard let target = targetX else {
            enter(.idle, context: context)
            return
        }
        let speed = state == .run ? speeds.run : speeds.walk
        let step = speed * Float(dt)
        // Do not walk into another dog: stop a little short of it.
        let ahead = context.others.contains { ($0 - x) * (target > x ? 1 : -1) > 0 && abs($0 - x) < 0.5 }
        if abs(target - x) <= step || (ahead && arrival == nil) {
            if !ahead { x = target }
            if let facing = visitFacing {
                enter(.idle, context: context)
                idleVariant = rng.chance(0.5) ? "sniff" : "playBow"
                facingRight = facing
            } else if let then = arrival {
                let eats = eatOnArrival
                enter(then, context: context)
                if eats {
                    eating = true
                    stateLength = 2.6
                }
            } else {
                enter(rng.chance(0.25 + personality.restfulness * 0.2) ? .sit : .idle, context: context)
            }
        } else {
            x += target > x ? step : -step
            facingRight = target > x
        }
        if timeInState > 40 { enter(.idle, context: context) }  // safety net
    }

    /// A spot to walk to, about `distance` meters away, inside the strip (or past an edge that
    /// leads to another display).
    private mutating func pickTarget(distance: Float, context: DogContext) -> Float {
        let low = context.walkable.lowerBound - (context.exitLeft ? distance : 0)
        let high = context.walkable.upperBound + (context.exitRight ? distance : 0)
        let reach = Float(rng.uniform(0.35...1)) * distance
        var goRight = rng.chance(0.5)
        if x + reach > high { goRight = false }
        if x - reach < low { goRight = true }
        var target = min(max(goRight ? x + reach : x - reach, low), high)
        // Do not stop on top of another dog.
        if let other = context.others.first(where: { abs($0 - target) < 0.6 }) {
            target = min(max(other + (target >= other ? 0.65 : -0.65), low), high)
        }
        // Past an end means going to the next display: go well past it, never stop on the edge.
        if target > context.walkable.upperBound { target = max(target, context.walkable.upperBound + 1.3) }
        if target < context.walkable.lowerBound { target = min(target, context.walkable.lowerBound - 1.3) }
        return abs(target - x) < 0.2 ? min(max(x + (goRight ? -0.5 : 0.5), low), high) : target
    }

    private mutating func updateEnergy(dt: Double, context: DogContext) {
        if state == .sleep {
            energy = min(1, energy + dt / 90)
            return
        }
        // About 20 minutes awake before tired; faster at night, when running, and after a
        // long time without anyone playing.
        var drain = dt / 1200 * (0.6 + personality.sleepiness * 0.8)
        if Self.isNight(context.hour) { drain *= 2.5 }
        if state == .run { drain *= 3 }
        if secondsSinceInteraction > 1800 { drain *= 1.5 }
        energy = max(0, energy - drain)
    }

    static func isNight(_ hour: Double) -> Bool { hour >= 22 || hour < 6 }
}

/// Small deterministic random number generator (SplitMix64).
struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func uniform(_ range: ClosedRange<Double>) -> Double {
        Double.random(in: range, using: &self)
    }

    mutating func chance(_ probability: Double) -> Bool {
        Double.random(in: 0..<1, using: &self) < probability
    }

    /// Picks one option by weight.
    mutating func pick<T>(_ options: [(T, Double)]) -> T {
        let total = options.reduce(0) { $0 + max($1.1, 0) }
        var roll = Double.random(in: 0..<max(total, .leastNonzeroMagnitude), using: &self)
        for (value, weight) in options {
            roll -= max(weight, 0)
            if roll < 0 { return value }
        }
        return options[options.count - 1].0
    }
}
