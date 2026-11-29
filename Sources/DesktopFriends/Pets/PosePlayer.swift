import simd

/// Plays clips with smooth crossfades, adds procedural motion on top, and hands the pose to
/// the pet for skinning.
@MainActor
final class PosePlayer {
    struct Layer {
        var clip: ModelIndex.Clip
        var time: Double = 0
        var loop: Bool
        var speed: Double
    }

    private let pet: Pet
    private var current: Layer?
    private var previous: Layer?
    private var fadeElapsed: Double = 0
    private var fadeDuration: Double = 0
    private var pose: [JointPose] = []
    private var previousPose: [JointPose] = []

    /// Tail wag: peak angle in radians and cycles per second. Mood will drive these in M1.
    var wagAmplitude: Float = 0.3
    var wagFrequency: Float = 1.6
    private var wagPhase: Float = 0
    /// Fixed tail angle in radians instead of the wag cycle (used by snapshot checks).
    var wagOverride: Float?

    private(set) var currentClipName: String?

    init(pet: Pet) {
        self.pet = pet
    }

    /// Starts the clip mapped to a semantic state (for example "walk").
    /// Returns false when the pet has no clip for that state.
    @discardableResult
    func play(state: String, loop: Bool = true, fade: Double = 0.3, speed: Double = 1) -> Bool {
        guard let name = pet.definition.clips[state], let clip = pet.asset.data.index.clip(named: name) else {
            return false
        }
        if currentClipName == name {
            current?.speed = speed
            return true
        }
        previous = current
        current = Layer(clip: clip, loop: loop, speed: speed)
        currentClipName = name
        fadeElapsed = 0
        fadeDuration = previous == nil ? 0 : fade
        return true
    }

    func advance(_ dt: Double) {
        if var layer = current {
            layer.time += dt * layer.speed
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
        wagPhase = (wagPhase + Float(dt) * wagFrequency * 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
    }

    /// Samples the clips, blends, adds procedural motion and updates the pet's skinning.
    func apply() {
        guard let current else { return }
        pet.track.sample(current.clip, at: current.time, loop: current.loop, into: &pose)
        if let previous, fadeDuration > 0 {
            pet.track.sample(previous.clip, at: previous.time, loop: previous.loop, into: &previousPose)
            let w = Float(min(fadeElapsed / fadeDuration, 1))
            let s = w * w * (3 - 2 * w)
            for j in pose.indices {
                pose[j] = JointPose.mix(previousPose[j], pose[j], s)
            }
        }
        addTailWag(to: &pose)
        pet.setPose(pose)
    }

    private func addTailWag(to pose: inout [JointPose]) {
        let angle = wagOverride ?? sin(wagPhase) * wagAmplitude
        guard angle != 0 else { return }
        for (k, j) in pet.tailJoints.enumerated() where j < pose.count {
            // Most of the swing at the base, a little more along the tail.
            let share: Float = k == 0 ? 1 : 0.3
            pet.rotate(joint: j, in: &pose, by: angle * share, aroundPetAxis: pet.tailWagAxis)
        }
    }
}
