import Foundation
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
        let seen = Self.run(&dog, seconds: 1800)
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
        // It may turn on the spot first, then moves at its own pace.
        while dog.state == .wander, dog.x == start { dog.update(dt: 0.05, context: Self.day) }
        let moving = dog.x
        dog.update(dt: 0.5, context: Self.day)
        if dog.state == .wander, dog.look.animation == "walk" {
            #expect(abs(abs(dog.x - moving) - Self.speeds.walk * dog.look.pace * 0.5) < 0.001)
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
            for _ in 0..<20_000 {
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

    @Test func onlyCuriousDogsCareAboutTheCursor() {
        var aloof = Self.dog(curiosity: 0)  // the Shiba
        aloof.handle(.cursorNear(true), context: Self.day)
        aloof.handle(.hovered, context: Self.day)
        #expect(aloof.state == .idle)
        var dog = Self.dog(curiosity: 0.1)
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
        let seen = DogBehaviorTests.run(&dog, seconds: 1800)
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
        for _ in 0..<36_000 {
            dog.update(dt: 0.1, context: context)
            best = max(best, dog.x)
        }
        #expect(best > 1.2)
    }
}

/// The real dogs, a simulated working day at a time: how they spend it, and that they differ.
struct DogDayTests {
    struct Day {
        var share: [String: Double] = [:]
        var looks: [String: Double] = [:]
        var walks = 0, turnsBack = 0
        var walkStarts: [Double] = []
        var together = 0.0
        var overlap = 0.0
    }

    static let ids = ["shiba", "golden", "corgi"]

    /// Three dogs on one 6.6 m strip for `hours`, with the numbers the app uses.
    static func simulate(_ level: Liveliness, hours: Double, seed: UInt64) throws -> [String: Day] {
        var dogs: [DogBehavior] = [], days: [String: Day] = [:]
        for (i, id) in ids.enumerated() {
            let pet = try PetDefinition.load(from: PetDefinitionTests.resources.appending(path: "Pets/\(id)/pet.json"))
            let habits = try #require(pet.habits?[level.rawValue])
            dogs.append(DogBehavior(personality: pet.personality, speeds: .init(walk: 0.42, run: 1.4, trot: 0.5), habits: habits,
                                    quirks: pet.quirks ?? [], x: Float(i - 1) * 2, seed: seed &* 31 &+ UInt64(i)))
            days[id] = Day()
        }
        let dt = 0.1, steps = Int(hours * 3600 / dt)
        var lastWay: [Bool?] = [nil, nil, nil], lastWalk = [0.0, 0.0, 0.0]
        for step in 0..<steps {
            let moves = dogs.map { $0.state == .wander || $0.state == .run }
            for i in dogs.indices {
                var context = DogContext(walkable: -2.85...2.85, hour: 14)
                context.others = dogs.indices.filter { $0 != i }.map { dogs[$0].x }
                context.moving = dogs.indices.filter { $0 != i && moves[$0] }.count
                context.resting = dogs.indices.filter { $0 != i && (dogs[$0].state == .lie || dogs[$0].state == .sleep) }.map { dogs[$0].x }
                let before = dogs[i].state
                dogs[i].update(dt: dt, context: context)
                let now = dogs[i].state, id = ids[i], time = Double(step) * dt
                days[id]!.share[now.rawValue, default: 0] += 1 / Double(steps)
                days[id]!.looks[dogs[i].look.animation, default: 0] += 1 / Double(steps)
                if now == .wander, before != .wander {
                    days[id]!.walks += 1
                    days[id]!.walkStarts.append(time)
                    if let last = lastWay[i], last != dogs[i].facingRight, time - lastWalk[i] < 15 { days[id]!.turnsBack += 1 }
                    lastWay[i] = dogs[i].facingRight
                }
                if now == .wander { lastWalk[i] = time }
                let still: Set<DogState> = [.idle, .sit, .lie, .sleep]
                if still.contains(now), dogs[i].timeInState > 3,
                   dogs.indices.contains(where: { $0 != i && still.contains(dogs[$0].state) && dogs[$0].timeInState > 3 && abs(dogs[$0].x - dogs[i].x) < 0.6 }) {
                    days[id]!.overlap += 1 / Double(steps)
                }
                if moves[i], moves.filter({ $0 }).count > 1 { days[id]!.together += 1 / Double(steps) }
            }
        }
        return days
    }

    @Test(arguments: Liveliness.allCases) func calmAndDifferent(_ level: Liveliness) throws {
        let days = try Self.simulate(level, hours: 8, seed: 5)
        for id in Self.ids {
            let d = days[id]!, s = { (k: String) in Int(((d.share[k] ?? 0) * 100).rounded()) }
            #expect(d.overlap < 0.01, "\(id) sat on another dog \(d.overlap)")
            print("DAY \(level.rawValue) \(id): moving \(String(format: "%.1f", ((d.share["wander"] ?? 0) + (d.share["run"] ?? 0)) * 100))% stand \(s("idle")) sit \(s("sit")) lie \(s("lie")) sleep \(s("sleep")) | walks/10min \(String(format: "%.1f", Double(d.walks) / 48)) back \(d.turnsBack) together \(String(format: "%.1f", d.together * 100))% | \(d.looks.filter { $0.value > 0.004 }.sorted { $0.value > $1.value }.map { "\($0.key) \(Int(($0.value * 100).rounded()))" }.joined(separator: " "))")
        }
        let moving = Self.ids.map { (days[$0]!.share["wander"] ?? 0) + (days[$0]!.share["run"] ?? 0) }
        #expect(moving.allSatisfy { $0 < (level == .active ? 0.12 : 0.06) })  // it was 16 to 20%, with a walk every 12 s
        #expect(moving[0] < moving[1] && moving[1] < moving[2])  // Shiba calmest, Corgi busiest
        #expect((days["shiba"]!.share["lookAtCursor"] ?? 0) == 0)
        #expect((days["golden"]!.looks["smile"] ?? 0) > 0.2)  // sits and smiles at you
        #expect((days["corgi"]!.looks["wiggle"] ?? 0) > 0.01)
        #expect((days["corgi"]!.looks["sploot"] ?? 0) > 0.1)
    }

    @Test func chillWalksLessThanActive() throws {
        let active = try Self.simulate(.active, hours: 6, seed: 9), chill = try Self.simulate(.chill, hours: 6, seed: 9)
        for id in Self.ids { #expect(chill[id]!.walks < active[id]!.walks, "\(id)") }
    }

    @Test func dogsDoNotStartWalkingTogether() throws {
        let days = try Self.simulate(.active, hours: 8, seed: 21)
        let a = days["golden"]!.walkStarts, b = days["corgi"]!.walkStarts
        let close = a.filter { t in b.contains { abs($0 - t) < 2 } }.count
        #expect(Double(close) < Double(a.count) * 0.12)
    }
}

struct PantRhythmTests {
    /// Lengths of the stretches with the tongue out in some hours, and the share of time.
    static func hours(_ hours: Double, share: Double, seconds: ClosedRange<Double>, seed: UInt64) -> (stretches: [Double], share: Double) {
        var pant = PantRhythm(seed: seed, seconds: seconds), stretches: [Double] = [], length = 0.0, out = 0.0
        for _ in 0..<Int(hours * 108_000) {
            pant.update(dt: 1.0 / 30, share: share, effort: 0)
            if pant.pose.tip > 0.5 { length += 1.0 / 30; out += 1.0 / 30 } else if length > 0 { stretches.append(length); length = 0 }
        }
        return (stretches, out / 3600 / hours)
    }

    static func spread(_ values: [Double]) -> Double {
        let mean = values.reduce(0, +) / Double(values.count)
        return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot()
    }

    /// The owner's order: the Golden's stretches differ most, then the Corgi's, then the Shiba's.
    @Test func goldenVariesMostThenCorgiThenShiba() throws {
        var spreads: [Double] = []
        for (id, seed) in [("golden", UInt64(1)), ("corgi", 2), ("shiba", 3)] {
            let pet = try PetDefinition.load(from: PetDefinitionTests.resources.appending(path: "Pets/\(id)/pet.json"))
            let p = pet.personality, h = Self.hours(6, share: p.panting, seconds: p.pantSeconds[0]...p.pantSeconds[1], seed: seed)
            let real = h.stretches.filter { $0 > 0.6 }.sorted()  // leaves out licks
            spreads.append(Self.spread(real))
            print("PANT \(id): out \(String(format: "%.1f", h.share * 100))%, \(real.count) stretches in 6 h, shortest \(String(format: "%.1f", real[0])), middle \(String(format: "%.1f", real[real.count / 2])), longest \(String(format: "%.1f", real.last!)), spread \(String(format: "%.1f", spreads.last!)) s")
            #expect(h.share < p.panting * 1.35 + 0.02)
        }
        #expect(spreads[0] > spreads[1] * 1.4 && spreads[1] > spreads[2] * 1.4)
    }

    @Test func noTwoBreathsAreTheSame() {
        var pant = PantRhythm(seed: 4, seconds: 20...40), last: Float = 0, rising = false, peaks: [(time: Double, size: Float)] = []
        for i in 0..<36_000 {
            pant.update(dt: 1.0 / 60, share: 0.9, effort: 0)
            guard pant.pose.jaw > 0.6 else { last = pant.pose.breath; continue }
            if rising, pant.pose.breath < last { peaks.append((Double(i) / 60, last)) }
            rising = pant.pose.breath > last
            last = pant.pose.breath
        }
        let gaps = zip(peaks.dropFirst(), peaks).map { $0.time - $1.time }.filter { $0 < 1.5 }
        #expect(peaks.count > 300)
        #expect(Self.spread(gaps) > 0.05)
        #expect(Self.spread(peaks.map { Double($0.size) }) > 0.1)
    }

    @Test func theTongueHangsDownWhenTheHeadTilts() {
        var a = PantRhythm(seed: 6, seconds: 60...90), b = a, difference = 0.0, n = 0.0
        for i in 0..<9000 {
            a.update(dt: 1.0 / 60, share: 0.95, effort: 0)
            b.update(dt: 1.0 / 60, share: 0.95, effort: 0, headRoll: 0.3)
            if i > 300 { difference += Double(a.pose.side - b.pose.side); n += 1 }
        }
        #expect(difference / n > 0.15)
    }

    @Test func shutWhileWalkingAndMoreAfterARun() {
        var pant = PantRhythm(seed: 8)
        for _ in 0..<300 { pant.update(dt: 1.0 / 30, share: 0, effort: 1) }
        #expect(pant.pose.jaw == 0 && pant.pose.tongue == 0)
        #expect(pant.warmth > 0.9)
        var after = 0, later = 0
        for i in 0..<18_000 {
            pant.update(dt: 1.0 / 30, share: 0.1, effort: 0)
            if pant.pose.tip > 0.5 { if i < 1800 { after += 1 } else if i > 9000 { later += 1 } }
        }
        #expect(after > 600)                  // most of the first minute
        #expect(later < after * 3)            // then it has cooled down (five minutes)
        #expect(pant.warmth < 0.01)
    }
}

struct DogsEnergySettingTests {
    @Test func chillUnlessTheOwnerPicksActive() throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).dogsEnergy == .chill)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"dogsEnergy": "active"}"#.utf8)).dogsEnergy == .active)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"dogsEnergy": "??", "dogSize": 0.8}"#.utf8)).dogSize == 0.8)
    }
}
