import Testing
@testable import DesktopFriends

/// State machine transitions, with a fixed seed and simulated time.
struct DogBehaviorTests {
    static let speeds = DogBehavior.Speeds(walk: 0.33, run: 1.1)
    static let day = DogContext(walkable: -3...3, hour: 14)

    static func dog(seed: UInt64 = 1, x: Float = 0, curiosity: Double = 0.5) -> DogBehavior {
        var personality = PetDefinition.Personality()
        personality.curiosity = curiosity
        return DogBehavior(personality: personality, speeds: speeds, x: x, seed: seed)
    }

    /// Runs the dog for `seconds` of simulated time and returns every state it was in.
    @discardableResult
    static func run(_ dog: inout DogBehavior, seconds: Double, context: DogContext = day, dt: Double = 0.1) -> [DogState] {
        var seen: [DogState] = []
        for _ in 0..<Int(seconds / dt) {
            dog.update(dt: dt, context: context)
            if seen.last != dog.state { seen.append(dog.state) }
        }
        return seen
    }

    @Test func startsIdleAndMovesOnByItself() {
        var dog = Self.dog()
        #expect(dog.state == .idle)
        let seen = Self.run(&dog, seconds: 300)
        #expect(seen.count > 5)
        #expect(seen.contains(.wander))
    }

    @Test func sameSeedSameDay() {
        var a = Self.dog(seed: 42), b = Self.dog(seed: 42)
        #expect(Self.run(&a, seconds: 600) == Self.run(&b, seconds: 600))
        #expect(a.x == b.x)
    }

    @Test func staysOnItsStrip() {
        for seed in UInt64(1)...20 {
            var dog = Self.dog(seed: seed)
            for _ in 0..<6000 {
                dog.update(dt: 0.1, context: Self.day)
                #expect(Self.day.walkable.contains(dog.x), "seed \(seed) left the strip at \(dog.x)")
            }
        }
    }

    @Test func walksAtWalkSpeedAndStops() {
        var dog = Self.dog(seed: 3)
        while dog.state != .wander { dog.update(dt: 0.1, context: Self.day) }
        let target = try! #require(dog.targetX)
        let start = dog.x
        dog.update(dt: 1, context: Self.day)
        if dog.state == .wander {
            #expect(abs(abs(dog.x - start) - Self.speeds.walk) < 0.001)
            #expect(dog.facingRight == (target > start))
        }
        Self.run(&dog, seconds: 60)
        #expect(dog.state != .wander || dog.targetX != target)
    }

    @Test func mayWalkOffAnEdgeThatLeadsToAnotherDisplay() {
        let open = DogContext(walkable: -1...1, hour: 14, exitLeft: false, exitRight: true)
        var crossed = false
        for seed in UInt64(1)...30 where !crossed {
            var dog = Self.dog(seed: seed, x: 0.9)
            for _ in 0..<3000 {
                dog.update(dt: 0.1, context: open)
                if dog.x > 1.05 { crossed = true; break }
                #expect(dog.x >= -1)
            }
        }
        #expect(crossed)
    }

    @Test func clickMakesItSitAndWatchYou() {
        var dog = Self.dog()
        dog.handle(.clicked, context: Self.day)
        #expect(dog.state == .sit)
        #expect(dog.look.attention == .viewer)
        Self.run(&dog, seconds: 10)
        #expect(dog.look.attention == .none || dog.state == .sit)
    }

    @Test func clickWakesASleepingDog() {
        var dog = Self.dog(seed: 5)
        // Tire it out at night until it sleeps.
        let night = DogContext(walkable: -3...3, hour: 2)
        var slept = false
        for _ in 0..<200_000 where !slept {
            dog.update(dt: 0.5, context: night)
            slept = dog.state == .sleep
        }
        #expect(slept)
        dog.handle(.clicked, context: night)
        #expect(dog.state == .idle)
    }

    @Test func sleepRefillsEnergy() {
        var dog = Self.dog(seed: 9)
        let night = DogContext(walkable: -3...3, hour: 23)
        var lowest = 1.0
        var sawSleep = false
        for _ in 0..<200_000 {
            dog.update(dt: 0.5, context: night)
            lowest = min(lowest, dog.energy)
            if dog.state == .sleep { sawSleep = true }
            if sawSleep, dog.state != .sleep { break }
        }
        #expect(sawSleep)
        #expect(dog.energy > lowest)
    }

    @Test func doubleClickBarksThenSettles() {
        var dog = Self.dog()
        dog.handle(.doubleClicked, context: Self.day)
        #expect(dog.state == .bark)
        Self.run(&dog, seconds: 1.5)
        #expect(dog.state != .bark)
    }

    @Test func dragDropFallLand() {
        var dog = Self.dog()
        dog.handle(.dragStarted, context: Self.day)
        #expect(dog.state == .dragged)
        Self.run(&dog, seconds: 5)
        #expect(dog.state == .dragged)
        dog.place(x: 1.5, height: 0.6)
        dog.handle(.dropped(height: 0.6), context: Self.day)
        #expect(dog.state == .falling)
        let seen = Self.run(&dog, seconds: 1, dt: 0.01)
        #expect(dog.height == 0)
        #expect(seen.contains(.idle))
        #expect(dog.x == 1.5)
    }

    @Test func alertHoldsUntilCalm() {
        var dog = Self.dog()
        dog.handle(.alert(true), context: Self.day)
        #expect(dog.state == .alert)
        Self.run(&dog, seconds: 120)
        #expect(dog.state == .alert)
        dog.handle(.alert(false), context: Self.day)
        #expect(dog.state == .happy)
        #expect(dog.look.wag == 1)
    }

    @Test func curiousDogWatchesTheCursorThenGoesBack() {
        var dog = Self.dog(curiosity: 1)
        dog.handle(.clicked, context: Self.day)  // sitting
        dog.handle(.cursorNear(true), context: Self.day)
        #expect(dog.state == .lookAtCursor)
        #expect(dog.look.animation == "sit")
        #expect(dog.look.attention == .cursor)
        Self.run(&dog, seconds: 3)
        #expect(dog.state == .lookAtCursor)  // cursor still near
        dog.handle(.cursorNear(false), context: Self.day)
        Self.run(&dog, seconds: 2)
        #expect(dog.state == .sit)

        // A cursor that stays near does not hold the dog forever.
        var other = Self.dog(curiosity: 1)
        other.handle(.cursorNear(true), context: Self.day)
        #expect(other.state == .lookAtCursor)
        Self.run(&other, seconds: 11)
        #expect(other.state != .lookAtCursor)
    }

    @Test func hoverAlwaysGetsALook() {
        var dog = Self.dog(curiosity: 0)
        dog.handle(.cursorNear(true), context: Self.day)
        #expect(dog.state == .idle)  // not curious: ignores a cursor that is only near
        dog.handle(.hovered, context: Self.day)
        #expect(dog.state == .lookAtCursor)
        #expect(dog.look.attention == .cursor)
    }

    @Test func pettingMakesItHappyAndKeepsItThere() {
        var dog = Self.dog()
        let before = dog.happiness
        dog.handle(.petted, context: Self.day)
        #expect(dog.state == .happy)
        #expect(dog.happiness > before)
        for _ in 0..<10 {  // keep stroking for a while
            Self.run(&dog, seconds: 1)
            dog.handle(.petted, context: Self.day)
        }
        #expect(dog.state == .happy)
        #expect(dog.happiness > 0.9)
        Self.run(&dog, seconds: 3)
        #expect(dog.state != .happy)
        Self.run(&dog, seconds: 3600)
        #expect(dog.happiness < 0.7)  // drifts back toward 0.5
    }

    @Test func landsCalmlyThenStands() {
        var dog = Self.dog()
        dog.handle(.dragStarted, context: Self.day)
        dog.place(x: 0, height: 4)
        dog.handle(.dropped(height: 4), context: Self.day)
        #expect(dog.look.animation == "falling")
        var seconds = 0.0, fastest: Float = 0
        while dog.state == .falling {
            let before = dog.height
            dog.update(dt: 0.01, context: Self.day)
            fastest = max(fastest, (before - dog.height) / 0.01)
            seconds += 0.01
        }
        #expect(fastest < 2.7)  // a drop from the top of the screen stays gentle
        #expect(seconds < 3)
        #expect(dog.state == .idle)
        #expect(dog.look.animation == "land")
        Self.run(&dog, seconds: 1)
        #expect(dog.state == .idle)
        #expect(dog.look.animation != "land")
    }

    @Test func frameRateFollowsWhatMoves() {
        var dog = Self.dog()
        #expect(dog.look.framesPerSecond == 15)
        dog.handle(.dragStarted, context: Self.day)
        #expect(dog.look.framesPerSecond == 30)
        var sleeper = Self.dog(seed: 5)
        let night = DogContext(walkable: -3...3, hour: 2)
        while sleeper.state != .sleep { sleeper.update(dt: 0.5, context: night) }
        #expect(sleeper.look.framesPerSecond < 10)
        #expect(sleeper.look.animation == "sleep")
    }

    @Test func randomPickRespectsWeights() {
        var rng = SeededRandom(seed: 7)
        var counts = [0, 0]
        for _ in 0..<10_000 { counts[rng.pick([(0, 1.0), (1, 3.0)])] += 1 }
        #expect(counts[1] > counts[0] * 2)
        #expect(rng.pick([(9, 0.0), (8, 1.0)]) == 8)
    }
}

extension DogBehaviorTests {
    /// Every animation name `DogBehavior.look` can ask for; each pet must define them all.
    static let animationsUsedByBehavior = [
        "idle", "lookAround", "sniff", "walk", "run", "sit", "lie", "sleep",
        "happy", "bark", "alert", "dragged", "falling",
    ]
}

/// Watcher, greeting, focus naps and other dogs.
struct DogSocialTests {
    static let day = DogBehaviorTests.day

    @Test func stareWalksToTheSpotThenSitsAndStares() {
        var dog = DogBehaviorTests.dog(x: -2)
        dog.handle(.alert(true), context: Self.day)
        #expect(dog.look.animation == "alert")
        #expect(dog.look.earsUp)
        dog.handle(.stare(atX: 0), context: Self.day)
        #expect(dog.state == .wander)
        DogBehaviorTests.run(&dog, seconds: 10)
        #expect(dog.state == .alert)
        #expect(abs(dog.x) < 0.01)
        #expect(dog.look.animation == "sit")
        DogBehaviorTests.run(&dog, seconds: 300)
        #expect(dog.state == .alert)  // keeps staring until you leave
    }

    @Test func barkingDuringAnAlertGoesBackToStaring() {
        var dog = DogBehaviorTests.dog()
        dog.handle(.alert(true), context: Self.day)
        dog.handle(.bark, context: Self.day)
        #expect(dog.state == .bark)
        DogBehaviorTests.run(&dog, seconds: 2)
        #expect(dog.state == .alert)
        dog.handle(.alert(false), context: Self.day)
        #expect(dog.state == .happy)
    }

    @Test func greetRunsOverAndIsHappy() {
        var dog = DogBehaviorTests.dog(x: -2)
        dog.handle(.greet(atX: 1), context: Self.day)
        #expect(dog.state == .run)
        let seen = DogBehaviorTests.run(&dog, seconds: 4)
        #expect(seen.contains(.happy))
        #expect(abs(dog.x - 1) < 0.01)
    }

    @Test func napLastsUntilWake() {
        var dog = DogBehaviorTests.dog()
        dog.handle(.nap, context: Self.day)
        DogBehaviorTests.run(&dog, seconds: 10)
        #expect(dog.state == .sleep)
        DogBehaviorTests.run(&dog, seconds: 3000)
        #expect(dog.state == .sleep)
        dog.handle(.wake, context: Self.day)
        #expect(dog.state == .idle)
        let seen = DogBehaviorTests.run(&dog, seconds: 120)
        #expect(seen.contains(.wander) || seen.contains(.run) || seen.contains(.sit))
    }

    @Test func dogsDoNotStandOnEachOther() {
        // Two dogs on a short strip for ten minutes: whenever both rest, they are apart.
        var a = DogBehaviorTests.dog(seed: 11, x: -1), b = DogBehaviorTests.dog(seed: 12, x: 1)
        var context = DogContext(walkable: -2...2, hour: 14)
        var closest: Float = 10
        for _ in 0..<6000 {
            context.others = [b.x]
            a.update(dt: 0.1, context: context)
            context.others = [a.x]
            b.update(dt: 0.1, context: context)
            // Both settled for at least half a second (passing by each other is fine).
            let resting: [DogState] = [.idle, .sit, .lie, .sleep]
            if resting.contains(a.state), resting.contains(b.state), a.timeInState > 0.5, b.timeInState > 0.5 {
                closest = min(closest, abs(a.x - b.x))
            }
        }
        #expect(closest > 0.4)
    }

    @Test func affectionateDogComesToTheCursor() {
        var personality = PetDefinition.Personality()
        personality.affection = 1
        var dog = DogBehavior(personality: personality, speeds: DogBehaviorTests.speeds, x: -2, seed: 4)
        var context = Self.day
        context.cursorX = 2
        var best: Float = -2
        for _ in 0..<1200 {
            dog.update(dt: 0.1, context: context)
            best = max(best, dog.x)
        }
        #expect(best > 1.2)
    }
}
