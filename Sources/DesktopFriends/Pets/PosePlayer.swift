import simd

/// Plays a pet's states: clips (or parts of clips) with smooth crossfades, procedural poses
/// blended on top, a head turn toward a point, and the tail wag. Then hands the pose to the
/// pet for skinning.
@MainActor
final class PosePlayer {
    struct Layer {
        var clip: ModelIndex.Clip
        var time: Double = 0
        var loop: Bool
        var speed: Double
    }

    private struct ActiveRecipe {
        let name: String
        let recipe: Rig.Recipe
        var weight: Float
    }

    private let pet: Pet
    private var current: Layer?
    private var previous: Layer?
    /// Plays after the current layer (an intro clip) has finished.
    private var queued: Layer?
    private var fadeElapsed: Double = 0
    private var fadeDuration: Double = 0
    private var recipeIn: ActiveRecipe?
    private var recipeOut: ActiveRecipe?
    private var pose: [JointPose] = []
    private var previousPose: [JointPose] = []
    private var basePose: [JointPose] = []

    /// Where to look (world point), or nil to look straight ahead. Blends in and out.
    var lookTarget: SIMD3<Float>?
    private var lastLookTarget: SIMD3<Float>?
    private var lookWeight: Float = 0

    /// Tail wag: peak angle in radians and cycles per second. Mood drives these.
    var wagAmplitude: Float = 0.3
    var wagFrequency: Float = 1.6
    private var wagPhase: Float = 0
    /// Fixed tail angle in radians instead of the wag cycle (used by snapshot checks).
    var wagOverride: Float?
    /// 0...1: slow sway, for hanging in the air while dragged.
    var sway: Float = 0
    /// 0...1: head thrown up for a bark. The controller pulses it.
    var barkPulse: Float = 0
    /// 0...1: ears perked forward.
    var earPerk: Float = 0
    private var motionTime: Float = 0

    /// The mouth laid over the clip (panting, licking).
    var mouth = MouthPose()

    private(set) var currentState: String?

    /// Speed of walking clips (the ground speed follows it, so paws do not slide).
    var pace: Double = 1
    /// This pet's own speed for everything it does in place.
    var tempo: Double = 1
    private static let gaits: Set<String> = ["walk", "trot", "run"]

    init(pet: Pet) {
        self.pet = pet
    }

    /// True when the current clip does not loop and has reached its end.
    var clipFinished: Bool {
        guard let current, !current.loop else { return false }
        return current.time >= current.clip.duration
    }

    /// Starts a semantic state from pet.json (for example "walk" or "sit").
    /// Returns false when the pet defines no look for that state.
    @discardableResult
    func play(state: String, fade: Double = 0.3) -> Bool {
        guard let look = pet.definition.states[state],
              let full = pet.asset.data.index.clip(named: look.clip)
        else { return false }
        if currentState == state { return true }
        let before = currentState
        currentState = state

        let clip = Self.slice(full, from: look.from, to: look.to, fps: pet.asset.data.index.fps)
        var layer = Layer(clip: clip, loop: look.loop ?? true, speed: look.speed ?? 1)
        queued = nil
        if current != nil, let intro = (before.flatMap { look.introAfter?[$0] } ?? look.intro).flatMap({ pet.asset.data.index.clip(named: $0) }) {
            queued = layer
            layer = Layer(clip: intro, loop: false, speed: 1)
        }
        if let current, current.clip == layer.clip {
            self.current?.speed = layer.speed
            self.current?.loop = layer.loop
        } else {
            previous = current
            current = layer
            fadeElapsed = 0
            fadeDuration = previous == nil ? 0 : fade
        }

        let next = look.pose.flatMap { name in pet.rig.recipes[name].map { ActiveRecipe(name: name, recipe: $0, weight: 0) } }
        if next?.name != recipeIn?.name {
            if let leaving = recipeIn, leaving.weight > 0 { recipeOut = leaving }
            recipeIn = next
        }
        return true
    }

    /// Part of a clip as its own clip, so sampling and looping stay inside it.
    static func slice(_ clip: ModelIndex.Clip, from: Double?, to: Double?, fps: Double) -> ModelIndex.Clip {
        guard from != nil || to != nil else { return clip }
        let start = min(max(from ?? 0, 0), clip.duration)
        let end = min(max(to ?? clip.duration, start), clip.duration)
        let frames = Int(((end - start) * fps).rounded()) + 1
        return ModelIndex.Clip(name: clip.name, start: clip.start + start, end: clip.start + end, frames: frames)
    }

    func advance(_ dt: Double) {
        if var layer = current {
            layer.time += dt * layer.speed * (currentState.map(Self.gaits.contains) == true ? pace : tempo)
            current = layer
        }
        if var layer = previous {
            layer.time += dt * layer.speed
            previous = layer
        }
        if fadeElapsed < fadeDuration {
            fadeElapsed += dt
        } else {
            previous = nil
        }
        if let next = queued, clipFinished {
            previous = current
            current = next
            queued = nil
            fadeElapsed = 0
            fadeDuration = 0.2
        }
        if var recipe = recipeIn {
            recipe.weight = min(1, recipe.weight + Float(dt / max(recipe.recipe.blend, 0.01)))
            recipeIn = recipe
        }
        if var recipe = recipeOut {
            recipe.weight -= Float(dt / max(recipe.recipe.blend, 0.01))
            recipeOut = recipe.weight > 0 ? recipe : nil
        }
        if let lookTarget { lastLookTarget = lookTarget }
        let lookGoal: Float = lookTarget == nil ? 0 : 1
        lookWeight += (lookGoal - lookWeight) * min(1, Float(dt) * 5)
        wagPhase = (wagPhase + Float(dt) * wagFrequency * 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
        motionTime = (motionTime + Float(dt)).truncatingRemainder(dividingBy: 1000)
    }

    /// True while something still changes without the clip playing (blends, head turn, wag).
    var isSettling: Bool {
        previous != nil || queued != nil || recipeOut != nil || (recipeIn.map { $0.weight < 1 } ?? false)
            || (lookTarget == nil ? lookWeight > 0.01 : lookWeight < 0.99)
    }

    /// Samples, blends, adds procedural motion and updates the pet's skinning.
    func apply() {
        guard let current else { return }
        let track = pet.track
        track.sample(current.clip, at: current.time, loop: current.loop, into: &pose)
        if let previous, fadeDuration > 0 {
            track.sample(previous.clip, at: previous.time, loop: previous.loop, into: &previousPose)
            let w = Float(min(fadeElapsed / fadeDuration, 1))
            let s = w * w * (3 - 2 * w)
            for j in pose.indices {
                pose[j] = JointPose.mix(previousPose[j], pose[j], s)
            }
        }
        for recipe in [recipeOut, recipeIn].compactMap({ $0 }) where recipe.weight > 0 {
            let w = smooth(recipe.weight)
            if let base = recipe.recipe.base {
                track.sample(base.clip, at: base.time, loop: false, into: &basePose)
                for j in pose.indices { pose[j] = JointPose.mix(pose[j], basePose[j], w) }
            }
            pet.apply(recipe.recipe, weight: w, to: &pose)
        }
        if lookWeight > 0.001, let target = lookTarget ?? lastLookTarget {
            pet.look(at: target, weight: smooth(lookWeight), in: &pose)
        }
        pet.applyShape(to: &pose)
        addPanting(to: &pose)
        addBodyMotion(to: &pose)
        addTailWag(to: &pose)
        pet.setPose(pose)
    }

    /// The open mouth of the "pant" clip over whatever plays, then this breath, the swing of the
    /// tongue and a tiny nod on top.
    private func addPanting(to pose: inout [JointPose]) {
        guard mouth.jaw > 0 || mouth.tongue > 0 || mouth.tip > 0, let name = pet.definition.states["pant"]?.clip,
              let clip = pet.asset.data.index.clip(named: name) else { return }
        pet.track.sample(clip, at: 0, loop: true, into: &basePose)
        for (j, part) in pet.rig.mouth {
            let w = part == .tongue ? mouth.tongue : part == .tip ? mouth.tip : min(mouth.jaw, 1)
            pose[j] = JointPose.mix(pose[j], basePose[j], w)
            switch part {
            case .jaw:
                pet.rotate(joint: j, in: &pose, by: -(0.085 * mouth.breath + max(0, mouth.jaw - 1) * 0.25), aroundPetAxis: [0, 0, 1])
            case .tongue:
                pet.rotate(joint: j, in: &pose, by: mouth.side * 0.30 * w, aroundPetAxis: [0, -1, 0])
                pose[j].translation.y += 0.007 * w  // keeps clear of the lip while it moves
            case .tip:
                pet.rotate(joint: j, in: &pose, by: mouth.side * w, aroundPetAxis: [1, 0, 0])
                pet.rotate(joint: j, in: &pose, by: (0.16 * mouth.wave - 0.13) * w + 1.5 * mouth.curl, aroundPetAxis: [0, 0, 1])
                // Soft: flatter and wider as the breath goes over it, hardly longer.
                pose[j].scale.x *= 0.80 - 0.10 * mouth.wave
                pet.rotate(joint: j, in: &pose, by: mouth.side * 0.35 * w, aroundPetAxis: [0, 1, 0])  // one edge lifts
                pose[j].scale.y *= 1 + 0.05 * mouth.wave
                pose[j].scale.z *= 1.04 + 0.10 * mouth.wave
            case .lid: break
            }
        }
        if let head = pet.rig.head {
            pet.rotate(joint: head, in: &pose, by: (Float(pet.definition.personality.pantNod) + 0.022 * mouth.body) * min(mouth.jaw, 1), aroundPetAxis: [0, 0, 1])
            pose[head].translation.y += 0.006 * mouth.body
        }
        if let belly = pet.rig.belly {  // the flanks pump along
            pose[belly].scale.z *= 1 + 0.045 * mouth.body
            pose[belly].scale.y *= 1 + 0.03 * mouth.body
        }
    }

    /// Ear perk, bark head toss, and sway (slow swing while held).
    private func addBodyMotion(to pose: inout [JointPose]) {
        if earPerk > 0 {
            for j in pet.rig.ears {
                pet.rotate(joint: j, in: &pose, by: 0.3 * earPerk, aroundPetAxis: [0, 0, 1])
            }
        }
        if barkPulse > 0 {
            for j in [pet.rig.neck.first, pet.rig.head].compactMap({ $0 }) {
                pet.rotate(joint: j, in: &pose, by: 0.2 * barkPulse, aroundPetAxis: [0, 0, 1])
            }
        }
        guard let body = pet.rig.body, sway > 0 else { return }
        if sway > 0 {
            pet.rotate(joint: body, in: &pose, by: sin(motionTime * 2 * .pi * 0.8) * 0.1 * sway, aroundPetAxis: [1, 0, 0])
            pet.rotate(joint: body, in: &pose, by: sin(motionTime * 2 * .pi * 0.55) * 0.06 * sway, aroundPetAxis: [0, 0, 1])
        }
    }

    private func smooth(_ w: Float) -> Float {
        let c = min(max(w, 0), 1)
        return c * c * (3 - 2 * c)
    }

    private func addTailWag(to pose: inout [JointPose]) {
        let angle = wagOverride ?? sin(wagPhase) * wagAmplitude
        guard angle != 0 else { return }
        for (k, j) in pet.rig.tail.enumerated() where j < pose.count {
            // Most of the swing at the base, a little more along the tail.
            let share: Float = k == 0 ? 1 : 0.3
            pet.rotate(joint: j, in: &pose, by: angle * share, aroundPetAxis: pet.rig.tailWagAxis)
        }
    }
}
