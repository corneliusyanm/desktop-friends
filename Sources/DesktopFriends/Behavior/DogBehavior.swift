import Foundation

/// The owner's "Dogs' Energy" setting.
enum Liveliness: String, Codable, CaseIterable, Sendable {
    case active, chill
}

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
    /// How many other dogs are walking or running now.
    var moving = 0
    /// Where other dogs are lying or sleeping (good spots for a nap side by side).
    var resting: [Float] = []
}

/// What the rest of the app should show for a dog, derived from its behavior.
struct DogLook: Equatable, Sendable {
    /// pet.json state to play ("idle", "walk", "sit", ...).
    var animation: String
    /// Look at the cursor or at the viewer, or straight ahead.
    var attention: Attention
    /// 0 = side on, 1 = turned toward the viewer a bit, 2.75 = facing you, -2.75 = back to you.
    var faceViewer: Float
    /// Tail wag strength 0...1 (also sets the speed).
    var wag: Float
    /// Frames per second this moment needs. 0 means nothing moves.
    var framesPerSecond: Int
    /// Ears perked (watching you on a blocked site).
    var earsUp = false
    /// Clip speed for walking animations; the ground speed follows, so paws do not slide.
    var pace: Float = 1

    enum Attention: Equatable, Sendable {
        case none, cursor, viewer
    }
}

/// One dog's behavior as plain logic: no rendering, no wall clock, seeded random numbers,
/// so every transition can be unit tested. The controller feeds it time and events and
/// reads back its position and `look`.
///
/// Rhythm: a dog spends long blocks in one posture (stand, sit, lie, sleep), picked so the shares
/// in `Habits` come out. Inside a block it changes its look every now and then (its quirks), so
/// staying in place is not boring. Walks come from the dog's own timer, not from the postures, and
/// always go somewhere: a favorite spot, a friend, the cursor, or a bit further the same way.
struct DogBehavior {
    typealias Habits = PetDefinition.Habits
    typealias Quirk = PetDefinition.Quirk

    struct Speeds: Equatable, Sendable {
        var walk: Float
        var run: Float
        var trot: Float?
    }

    /// Dogs keep about this far apart (meters, center to center).
    static let gap: Float = 0.8
    static let trotPace: Float = 0.8, runPace: Float = 0.85

    let personality: PetDefinition.Personality
    let speeds: Speeds
    private(set) var habits: Habits
    let quirks: [Quirk]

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
    /// The look inside the current posture (idle, lookAround, sniff, or a quirk's animation).
    private(set) var variant = "idle"
    /// How far it is turned to the viewer while it stays put (see `DogLook.faceViewer`).
    private(set) var face: Float = 0.6
    /// 0...1. Petting raises it; it drifts back to 0.5. Happier dogs wag more.
    private(set) var happiness: Double = 0.5

    private var verticalSpeed: Float = 0
    private var cursorIsNear = false
    private var cursorLeftAt: Double?
    private var postureBeforeLook: DogState = .idle
    private var alertActive = false
    private var watchingViewer = false
    private var landed = false
    private var quirk: Quirk?
    /// Time left in the current posture. The posture's looks change inside it.
    private var blockLeft: Double = 0
    /// What to do when the current short stop is over.
    private var planned: DogState?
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
    /// Seconds (awake) until it feels like walking, and until a sudden run.
    private var walkIn: Double = 0
    private var runIn: Double = .infinity
    private var legsLeft = 0
    private var trotting = false
    /// Seconds since it last walked. Soon after, it does not turn back.
    private var sinceWalk: Double = 1000
    /// Turning on the spot before a walk (seconds left).
    private var turning: Double = 0
    /// A spot it likes for a while.
    private var favorite: Float?
    private var favoriteFor: Double = 0
    /// Tricks it did a moment ago, with the seconds until it may do them again.
    private var resting: [String: Double] = [:]
    private var rng: SeededRandom

    init(personality: PetDefinition.Personality, speeds: Speeds, habits: Habits = Habits(), quirks: [Quirk] = [],
         x: Float = 0, seed: UInt64) {
        self.personality = personality
        self.speeds = speeds
        self.habits = habits
        self.quirks = quirks
        self.x = x
        rng = SeededRandom(seed: seed)
        stateLength = rng.uniform(2...4)
        facingRight = rng.chance(0.5)
        blockLeft = stateLength
        scheduleWalk(first: true)
        scheduleRun()
    }

    /// The energy setting changed.
    mutating func setHabits(_ new: Habits) {
        guard new != habits else { return }
        habits = new
        scheduleWalk(first: true)
        scheduleRun()
    }

    // MARK: Events

    mutating func handle(_ event: DogEvent, context: DogContext) {
        switch event {
        case .cursorNear(let near):
            cursorIsNear = near
            if near {
                cursorLeftAt = nil
                let calm: [DogState] = [.idle, .sit, .lie]
                if calm.contains(state), lookCooldown <= 0 {
                    lookCooldown = rng.uniform(30...90)
                    if rng.chance(personality.curiosity) {
                        postureBeforeLook = state
                        enter(.lookAtCursor, length: rng.uniform(4...9), context: context)
                    }
                }
            } else if state == .lookAtCursor {
                cursorLeftAt = timeInState
            }
        case .hovered:
            cursorIsNear = true
            cursorLeftAt = nil
            if personality.curiosity > 0, [.idle, .wander, .sit, .lie].contains(state) {
                postureBeforeLook = state == .wander ? .idle : state
                enter(.lookAtCursor, length: rng.uniform(6...12), context: context)
            }
        case .clicked:
            interacted()
            if state == .sleep || state == .lie {
                enter(.idle, context: context)
            } else if ![.dragged, .falling, .alert].contains(state) {
                watchingViewer = true
                enter(.sit, length: rng.uniform(5...9), context: context)
                // A dog with its own way of sitting for you (the Golden's smile) does that.
                if let own = quirks.first(where: { $0.posture == "sit" && $0.gaze == true }) { show(own) }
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
        sinceWalk += dt
        if state != .sleep {
            walkIn -= dt * (Self.isNight(context.hour) ? 0.3 : 1)
            runIn -= dt
        }
        for (trick, left) in resting { resting[trick] = left > dt ? left - dt : nil }
        favoriteFor -= dt
        if favoriteFor <= 0 {
            favoriteFor = rng.uniform(600...1500)
            favorite = Float(rng.uniform(Double(context.walkable.lowerBound)...Double(context.walkable.upperBound)))
        }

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
                enter(postureBeforeLook, length: rng.uniform(8...20), keepFace: true, context: context)
            } else if timeInState >= stateLength {
                enter(postureBeforeLook, length: rng.uniform(8...20), keepFace: true, context: context)
            }
        case .happy, .bark:
            if timeInState >= stateLength {
                enter(state == .bark && alertActive ? .alert : .idle, context: context)
            }
        case .idle, .sit, .lie, .sleep:
            stay(dt: dt, context: context)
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
            return DogLook(animation: variant, attention: quirk?.gaze == true ? .viewer : .none, faceViewer: face,
                           wag: quirk?.wag ?? Float(0.1 + happiness * 0.3), framesPerSecond: quirk?.quick == true ? fast : calm)
        case .wander:
            return DogLook(animation: trotting ? "trot" : "walk", attention: .none, faceViewer: 0, wag: 0.3,
                           framesPerSecond: fast, pace: trotting ? Self.trotPace : habits.pace)
        case .run:
            return DogLook(animation: "run", attention: .none, faceViewer: 0, wag: 0.6, framesPerSecond: fast, pace: Self.runPace)
        case .sit:
            if let quirk {
                return DogLook(animation: quirk.animation, attention: watchingViewer || quirk.gaze == true ? .viewer : .none,
                               faceViewer: face, wag: quirk.wag ?? 0.2, framesPerSecond: quirk.quick == true ? fast : calm)
            }
            return DogLook(animation: "sit", attention: watchingViewer ? .viewer : .none,
                           faceViewer: watchingViewer ? 1 : face, wag: watchingViewer ? 0.5 : 0.2, framesPerSecond: calm)
        case .lie:
            return DogLook(animation: quirk?.animation ?? "lie", attention: quirk?.gaze == true ? .viewer : .none,
                           faceViewer: face, wag: quirk?.wag ?? 0.1, framesPerSecond: 10)
        case .sleep:
            return DogLook(animation: "sleep", attention: .none, faceViewer: face, wag: 0, framesPerSecond: 6)
        case .lookAtCursor:
            let posture = postureBeforeLook == .sit ? "sit" : postureBeforeLook == .lie ? "lie" : "idle"
            return DogLook(animation: posture, attention: .cursor, faceViewer: face, wag: 0.5, framesPerSecond: fast)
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

    /// How much of the time it pants in what it does now. 0 keeps the mouth as the clip has it:
    /// shut while walking and sleeping; running, being petted and the like bring their own face.
    var pantShare: Double {
        let ownFace: Set<String> = ["playBow", "sitHabit", "land", "sniff"]
        switch state {
        case .idle, .sit, .lie, .lookAtCursor:
            if ownFace.contains(look.animation) { return 0 }
            return quirk?.pant ?? personality.panting
        default: return 0
        }
    }

    /// How fast it gets warm now, 0...1.
    var effort: Double {
        switch state {
        case .run: return 1
        case .wander: return trotting ? 0.3 : 0.04
        case .happy: return 0.5
        default: return look.animation == "playBow" ? 0.5 : 0
        }
    }

    // MARK: Inside

    private mutating func interacted() {
        secondsSinceInteraction = 0
    }

    /// Standing, sitting, lying or sleeping: change the look now and then, get up for a walk, or
    /// move on to another posture when the block is over.
    private mutating func stay(dt: Double, context: DogContext) {
        let down = state == .lie || state == .sleep
        // Too close to another dog: one of them steps aside after a moment. (A dog that is lying
        // down stays put; the other one moves.)
        if !down, !watchingViewer, context.moving == 0, planned != .wander,
           let other = context.others.first(where: { abs($0 - x) < Self.gap - 0.1 }), rng.chance(dt * 0.7) {
            let spot = min(max(other + (x >= other ? Self.gap : -Self.gap), context.walkable.lowerBound), context.walkable.upperBound)
            if abs(spot - x) > 0.05, abs(spot - other) > abs(x - other) + 0.05 {
                walk(to: spot, then: .idle, running: false, context: context)
                return
            }
        }
        // It finishes what it is doing (a trick, or the first moment of a new look) before it gets up.
        let free = timeInState >= stateLength || (quirk?.rest == nil && timeInState > 3)
        if free, state != .sleep, !napping, !watchingViewer, !alertActive, planned == nil {
            if runIn <= 0 {
                scheduleRun()
                if context.moving == 0, energy > 0.3 { getUp(for: .run, context: context); return }
            }
            if walkIn <= 0 {
                if context.moving > 0, rng.chance(0.8) {
                    walkIn = rng.uniform(6...20)  // let the other one go first
                } else {
                    scheduleWalk()
                    legsLeft = Int(rng.uniform(1...(Double(max(habits.legs, 1)) + 0.999)))
                    getUp(for: .wander, context: context)
                    return
                }
            }
        }
        guard timeInState >= stateLength else { return }
        blockLeft -= timeInState
        if napping {
            enter(state == .lie ? .sleep : .lie, length: state == .lie ? .infinity : 3, context: context)
        } else if let next = planned {
            planned = nil
            follow(next, context: context)
        } else if blockLeft > 3, state != .sleep {
            timeInState = 0
            pickLook(newBlock: false)
        } else {
            changePosture(context: context)
        }
    }

    /// Stands up first if it has to, then goes.
    private mutating func getUp(for next: DogState, context: DogContext) {
        if state == .idle {
            follow(next, context: context)
        } else {
            enter(.idle, length: rng.uniform(1.2...2.4), context: context)
            planned = next
        }
    }

    private mutating func follow(_ next: DogState, context: DogContext) {
        switch next {
        case .wander: stroll(context: context)
        default: enter(next, context: context)
        }
    }

    /// Picks the next posture. Weights are share divided by typical length, so the time spent in
    /// each posture comes out near its share.
    private mutating func changePosture(context: DogContext) {
        let tired = energy < 0.3, night = Self.isNight(context.hour)
        let next = rng.pick([
            (DogState.idle, habits.stand / 25),
            (.sit, habits.sit / 95),
            (.lie, habits.lie * (tired ? 1.2 : 1) / 160),
            (.sleep, habits.sleep * (tired ? 1.6 : 1) * (night ? 6 : 1) / 420),
        ])
        switch (state, next) {
        case (.sleep, _):
            // Lifts its head and looks around; often it goes right back to sleep.
            enter(.lie, length: rng.uniform(6...16), keepFace: true, context: context)
            if next != .lie { planned = next }
        case (.lie, .sleep):
            enter(.sleep, keepFace: true, context: context)
        case (.lie, .lie), (.sit, .sit):
            enter(state, keepFace: true, context: context)
        case (.lie, _):
            enter(.idle, length: rng.uniform(3...6), context: context)
            if next == .sit { planned = .sit }
        case (.idle, _) where next != .idle && context.others.contains { abs($0 - x) < Self.gap - 0.1 }:
            enter(.idle, context: context)  // no room to settle here: it steps aside first
        case (_, .sleep):
            enter(.lie, length: rng.uniform(10...25), keepFace: state == .sit, context: context)
            planned = .sleep
        case (.idle, .lie):
            // Friendly dogs like to lie down next to one that is already resting.
            if sinceWalk > 20, let buddy = context.resting.first(where: { abs($0 - x) > 1 && abs($0 - x) < 4 }), rng.chance(personality.affection * 0.6) {
                walk(to: buddy + (x < buddy ? -Self.gap : Self.gap), then: .lie, running: false, context: context)
            } else {
                enter(.lie, context: context)
            }
        default:
            enter(next, context: context)
        }
    }

    /// Chooses how the current posture looks for the next while. A new block may turn the dog
    /// (toward you, or its back to you); inside a block it keeps that direction.
    private mutating func pickLook(newBlock: Bool) {
        let posture = state.rawValue, usual: Float = state == .idle || state == .sit ? 0.6 : 0.5
        var options: [(Quirk?, Double)] = quirks.filter { $0.posture == posture && $0.weight > 0 && resting[$0.animation] == nil }.map { ($0, $0.weight) }
        options.append((nil, 1))
        if !newBlock {
            options = options.filter { abs(($0.0?.face ?? usual) - face) < 0.05 }
            if options.count > 1 { options = options.map { ($0.0, $0.0 == quirk ? $0.1 * 0.25 : $0.1) } }
        }
        if options.isEmpty { options = [(nil, 1)] }
        if let own = rng.pick(options) {
            show(own)
        } else {
            quirk = nil
            if newBlock { face = usual }
            switch state {
            case .idle:
                variant = rng.pick([("idle", 0.55), ("lookAround", 0.3), ("sniff", 0.15)])
                stateLength = rng.uniform(4...10)
            case .sit: stateLength = rng.uniform(10...25)
            default: stateLength = rng.uniform(15...40)
            }
        }
    }

    private mutating func show(_ own: Quirk) {
        quirk = own
        variant = own.animation
        face = own.face ?? 0.6
        if let rest = own.rest { resting[own.animation] = rest }
        if let low = own.seconds.first, let high = own.seconds.last, high >= low, !watchingViewer {
            stateLength = rng.uniform(low...high)
        }
    }

    private mutating func scheduleWalk(first: Bool = false) {
        guard habits.walks > 0 else { walkIn = .infinity; return }
        let outings = habits.walks / (Double(1 + max(habits.legs, 1)) / 2)
        // The timer rests while the dog sleeps, so make up for that.
        let mean = 600 / outings * (1 - min(habits.sleep / 100, 0.8))
        walkIn = mean * rng.uniform(first ? 0.1...1.2 : 0.4...1.6)
    }

    private mutating func scheduleRun() {
        runIn = habits.zoomies > 0 ? 3600 / habits.zoomies * rng.uniform(0.3...1.7) : .infinity
    }

    /// One walk with a purpose: over to the cursor, to a friend, to its favorite spot, or just a
    /// bit further the way it was going.
    private mutating func stroll(context: DogContext) {
        legsLeft -= 1
        enum Goal { case cursor(Float), friend(Float), favorite(Float), further }
        var goals: [(Goal, Double)] = [(.further, 1)]
        if let cursor = context.cursorX, abs(cursor - x) > 0.9 { goals.append((.cursor(cursor), personality.affection * 1.5)) }
        // Going somewhere may mean turning back, so not right after a walk.
        if sinceWalk > 20 {
            if let friend = context.others.min(by: { abs($0 - x) < abs($1 - x) }), (1.1...3.5).contains(abs(friend - x)) {
                goals.append((.friend(friend), 0.1 + personality.affection * 0.4))
            }
            if let favorite, (1.2...8).contains(abs(favorite - x)) { goals.append((.favorite(favorite), 0.5)) }
        }
        let longest = Float(habits.distance.last ?? 1.8)
        switch rng.pick(goals) {
        case .cursor(let at):
            let side: Float = at > x ? -0.45 : 0.45
            walk(to: x + min(max(at + side - x, -longest * 2), longest * 2), then: .sit, running: false, context: context)
        case .friend(let at):
            let fromLeft = x < at
            walk(to: at + (fromLeft ? -Self.gap : Self.gap), then: .idle, running: false, context: context)
            visitFacing = fromLeft
        case .favorite(let at):
            walk(to: x + min(max(at - x, -longest * 2), longest * 2), then: .idle, running: false, context: context)
            arrival = nil
        case .further:
            // No room to go (or only back, right after a walk): stay here.
            if !hasRoom(ahead: 0.6, right: facingRight, context: context),
               sinceWalk < 20 || !hasRoom(ahead: 0.6, right: !facingRight, context: context) {
                legsLeft = 0
                enter(.idle, context: context)
                return
            }
            enter(.wander, context: context)
        }
        trotting = abs((targetX ?? x) - x) > 1 && rng.chance(habits.trot)
    }

    /// Heads for a spot, then enters `then` (kept clear of the strip ends).
    private mutating func walk(to target: Float, then: DogState, running: Bool, context: DogContext) {
        let before = yaw
        enter(running ? .run : .wander, context: context)
        arrival = then
        targetX = min(max(target, context.walkable.lowerBound), context.walkable.upperBound)
        // Never aim at a spot another dog has (a dog that runs over to you may squeeze in).
        if !running, !alertActive, let spot = targetX { targetX = freeSpot(near: spot, context: context) }
        if let targetX { facingRight = targetX >= x }
        turning = turnTime(from: before)
    }

    /// The closest spot to `spot` with room around it. Its own place if there is none.
    private func freeSpot(near spot: Float, context: DogContext) -> Float {
        let free = { (at: Float) in
            context.walkable.contains(at) && !context.others.contains { abs($0 - at) < Self.gap - 0.02 }
        }
        if free(spot) { return spot }
        let sides = context.others.flatMap { [$0 - Self.gap, $0 + Self.gap] }.filter(free)
        return sides.min { abs($0 - spot) < abs($1 - spot) } ?? x
    }

    /// Where the body points now (radians, 0 = right, -pi = left), as the controller shows it.
    private var yaw: Float { Self.yaw(facingRight: facingRight, face: state == .wander || state == .run ? 0 : face) }

    /// Body direction for a side and a turn to the viewer. The controller uses it too.
    static func yaw(facingRight: Bool, face: Float) -> Float {
        (facingRight ? 0 : -.pi) + (facingRight ? -1 : 1) * 0.55 * face
    }

    /// Fastest turn on the spot (radians per second).
    static let turnSpeed: Float = 2.8

    private func turnTime(from before: Float) -> Double { Double(abs(yaw - before) / Self.turnSpeed) * 0.75 }

    private mutating func enter(_ next: DogState, length: Double? = nil, keepFace: Bool = false, context: DogContext) {
        let before = yaw
        if next != .sit { watchingViewer = false }
        if next != .wander, next != .run {
            arrival = nil
            visitFacing = nil
            eatOnArrival = false
        }
        eating = false
        landed = false
        planned = nil
        quirk = nil
        trotting = false
        if next != .lookAtCursor { cursorLeftAt = nil }
        let kept = face
        state = next
        timeInState = 0
        targetX = nil
        switch next {
        case .idle, .sit, .lie, .sleep:
            variant = next.rawValue
            if let length {
                stateLength = length
                face = next == .idle || next == .sit ? 0.6 : 0.5
                blockLeft = length
            } else {
                blockLeft = blockLength(next, context: context)
                pickLook(newBlock: true)
                if next == .sleep { stateLength = blockLeft }
                // Having just settled down, it does not get up again at once.
                if next == .sit || next == .lie { walkIn = max(walkIn, rng.uniform(20...50)) }
            }
            // Lying down or looking around keeps the direction it had; no spinning in its seat.
            if keepFace {
                face = kept
                if let shown = quirk, abs((shown.face ?? 0.6) - kept) > 0.05 {
                    quirk = nil
                    variant = next.rawValue
                }
            }
        case .happy: stateLength = length ?? 2.2
        case .bark: stateLength = length ?? 1.2
        case .wander:
            targetX = pickTarget(context: context)
            stateLength = .infinity
        case .run:
            let far = Float(rng.uniform(2.5...5))
            targetX = min(max(x + (x > (context.walkable.lowerBound + context.walkable.upperBound) / 2 ? -far : far),
                              context.walkable.lowerBound), context.walkable.upperBound)
            stateLength = .infinity
        default: stateLength = length ?? .infinity
        }
        if next == .wander || next == .run {
            if let targetX { facingRight = targetX >= x }
            turning = turnTime(from: before)
        }
    }

    /// How long it stays in a posture (seconds).
    private mutating func blockLength(_ state: DogState, context: DogContext) -> Double {
        let calm = habits.calm
        switch state {
        case .idle: return rng.uniform(8...28)
        case .sit: return rng.uniform(40...150) * calm
        case .lie: return rng.uniform(80...240) * calm
        default: return napping ? .infinity : rng.uniform(240...600) * calm * (Self.isNight(context.hour) ? 2 : 1)
        }
    }

    private mutating func move(dt: Double, context: DogContext) {
        guard let target = targetX else {
            enter(.idle, context: context)
            return
        }
        sinceWalk = 0
        if turning > 0 {  // steps around on the spot first
            turning -= dt
            return
        }
        let speed = state == .run ? speeds.run * Self.runPace
            : trotting ? (speeds.trot ?? speeds.walk) * Self.trotPace : speeds.walk * habits.pace
        let step = speed * Float(dt)
        // Do not walk into another dog: stop a little short of it.
        let ahead = context.others.contains { ($0 - x) * (target > x ? 1 : -1) > 0 && abs($0 - x) < Self.gap }
        if abs(target - x) <= step || (ahead && arrival == nil) {
            if !ahead { x = target }
            if let facing = visitFacing {
                enter(.idle, length: rng.uniform(4...8), context: context)
                variant = rng.chance(0.6) ? "sniff" : "playBow"
                facingRight = facing
            } else if arrival == .lie || arrival == .sit, !alertActive, context.others.contains(where: { abs($0 - x) < Self.gap - 0.1 }) {
                enter(.idle, context: context)  // somebody took the spot
            } else if let then = arrival {
                let eats = eatOnArrival
                enter(then, context: context)
                if eats {
                    eating = true
                    stateLength = 2.6
                }
            } else if legsLeft <= 0, !ahead, planned == nil, rng.chance(0.03) {
                // Now and then it changes its mind and goes back.
                enter(.idle, length: rng.uniform(3...8), context: context)
                variant = "lookAround"
                facingRight.toggle()
                legsLeft = 1
                planned = .wander
            } else if legsLeft > 0, !ahead {
                // A short stop to look or sniff, then on.
                enter(.idle, length: rng.uniform(3...9), context: context)
                variant = rng.pick([("idle", 0.3), ("lookAround", 0.35), ("sniff", 0.35)])
                planned = .wander
            } else {
                enter(.idle, context: context)
            }
        } else {
            x += target > x ? step : -step
            facingRight = target > x
        }
        if timeInState > 90 { enter(.idle, context: context) }  // safety net
    }

    /// Free floor on one side: no strip end and no other dog right there.
    private func hasRoom(ahead: Float, right: Bool, context: DogContext) -> Bool {
        let end = right ? context.walkable.upperBound - x : x - context.walkable.lowerBound
        let open = right ? context.exitRight : context.exitLeft
        return (end > ahead || open) && !context.others.contains { ($0 - x) * (right ? 1 : -1) > 0 && abs($0 - x) < Self.gap + 0.4 }
    }

    /// The next spot on a walk: mostly the same way as before, inside the strip (or past an edge
    /// that leads to another display).
    private mutating func pickTarget(context: DogContext) -> Float {
        let shortest = habits.distance.first ?? 0.7, longest = max(habits.distance.last ?? 1.8, shortest)
        let reach = Float(rng.uniform(shortest...longest) * (rng.chance(0.08) ? 2.5 : 1))
        let low = context.walkable.lowerBound - (context.exitLeft ? reach : 0)
        let high = context.walkable.upperBound + (context.exitRight ? reach : 0)
        // Soon after a walk it keeps its direction; later it still does more often than not.
        var goRight = facingRight == (sinceWalk < 20 || rng.chance(0.65))
        // Another dog in the way counts as an end.
        if !hasRoom(ahead: 0.6, right: goRight, context: context), hasRoom(ahead: 0.6, right: !goRight, context: context) { goRight.toggle() }
        var target = min(max(goRight ? x + reach : x - reach, low), high)
        // Do not stop on top of another dog.
        if let other = context.others.first(where: { abs($0 - target) < Self.gap }) {
            target = min(max(other + (target >= other ? Self.gap : -Self.gap), low), high)
        }
        // Past an end means going to the next display: go well past it, never stop on the edge.
        if target > context.walkable.upperBound { target = max(target, context.walkable.upperBound + 1.3) }
        if target < context.walkable.lowerBound { target = min(target, context.walkable.lowerBound - 1.3) }
        return target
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
