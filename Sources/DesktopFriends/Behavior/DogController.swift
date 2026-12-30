import Foundation
import simd

/// One dog: its behavior (what it is doing) turned into what you see (animation, facing,
/// head turn, tail wag, position). The strip it lives on drives it every frame.
@MainActor
final class DogController {
    let pet: Pet
    let player: PosePlayer
    private(set) var behavior: DogBehavior
    /// The cursor in this dog's world (meters), while it is near.
    var cursorWorld: SIMD3<Float>?
    private(set) var cursorIsNear = false
    private(set) var isHovered = false

    /// Called when the dog starts a bark (sound).
    var onBark: ((DogController) -> Void)?
    private var shownState: DogState = .idle
    private var pant: PantRhythm
    private var yaw: Float = 0
    private var happyTime: Double = 0
    private var trotTime: Double = 0
    private var animation = ""

    init(pet: Pet, x: Float, seed: UInt64, liveliness: Liveliness = .active) {
        self.pet = pet
        player = PosePlayer(pet: pet)
        let stretch = pet.definition.personality.pantSeconds
        pant = PantRhythm(seed: seed, seconds: (stretch.first ?? 1)...(stretch.last ?? 20))
        behavior = DogBehavior(
            personality: pet.definition.personality,
            speeds: .init(walk: pet.groundSpeed(for: "walk"), run: pet.groundSpeed(for: "run"),
                          trot: pet.definition.states["trot"] == nil ? nil : pet.groundSpeed(for: "trot")),
            habits: pet.definition.habits?[liveliness.rawValue] ?? .init(), quirks: pet.definition.quirks ?? [],
            x: x, seed: seed)
        // Every dog breathes and looks around at its own speed, so two never move in step.
        player.tempo = Double.random(in: 0.9...1.08)
        yaw = DogBehavior.yaw(facingRight: behavior.facingRight, face: behavior.look.faceViewer)
        if let forced = DebugOptions.forcedState { behavior.force(forced) }
        show(dt: 0)
    }

    var state: DogState { behavior.state }

    /// Frames per second this dog needs right now (more while poses are still blending).
    var framesPerSecond: Int {
        let wanted = behavior.look.framesPerSecond
        // Breathing with an open mouth is too quick for the resting frame rates.
        if player.isSettling { return max(wanted, 30) }
        return player.mouth.jaw > 0 ? max(wanted, 24) : wanted
    }

    func handle(_ event: DogEvent, context: DogContext) {
        behavior.handle(event, context: context)
    }

    /// Tells the dog whether the cursor is near; only changes become events.
    func setCursorNear(_ near: Bool, context: DogContext) {
        guard near != cursorIsNear else { return }
        cursorIsNear = near
        behavior.handle(.cursorNear(near), context: context)
    }

    /// The cursor is right over the dog (it always looks then).
    func setHovered(_ hovered: Bool, context: DogContext) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        if hovered { behavior.handle(.hovered, context: context) }
    }

    /// Holds the dog at a spot while it is dragged (meters; height above its ground).
    func hold(x: Float, height: Float) {
        behavior.place(x: x, height: max(0, height))
    }

    func update(dt: Double, context: DogContext) {
        behavior.update(dt: dt, context: context)
        if behavior.state != shownState {
            debugLog("\(pet.definition.id): \(shownState.rawValue) -> \(behavior.state.rawValue), energy \(String(format: "%.2f", behavior.energy))")
            if behavior.state == .bark { onBark?(self) }
            shownState = behavior.state
        }
        if let forced = DebugOptions.forcedState, behavior.state != forced, forced != .lookAtCursor {
            behavior.force(forced)
        }
        show(dt: dt)
    }

    /// The "Dogs' Energy" setting changed.
    func setLiveliness(_ level: Liveliness) {
        behavior.setHabits(pet.definition.habits?[level.rawValue] ?? .init())
    }

    /// Moves the dog by `dx` meters, walk target included (used when it changes display).
    func shift(by dx: Float) {
        behavior.shift(by: dx)
        pet.position.x += dx
    }

    private func show(dt: Double) {
        let look = behavior.look
        if look.animation != animation {
            // Optional looks (play bow, eat, land) fall back to plain idle on pets that lack them.
            // Landing starts at once: the paws are already on the floor.
            if !player.play(state: look.animation, fade: animation.isEmpty ? 0 : look.animation == "land" ? 0.08 : 0.3) {
                player.play(state: "idle", fade: 0.3)
            }
            animation = look.animation
        }

        player.pace = Double(look.pace)
        pant.update(dt: dt, share: behavior.pantShare, effort: behavior.effort, headRoll: pet.headRoll)
        player.mouth = pant.pose
        player.sway += ((behavior.state == .dragged ? 1 : 0) - player.sway) * min(1, Float(dt) * 4)
        // Two quick head tosses per bark.
        let t = Float(behavior.timeInState)
        let drama = Float(pet.definition.personality.drama)
        player.barkPulse = behavior.state == .bark && t < 0.7 ? pow(max(0, sin(t / 0.35 * .pi)), 0.6) * drama : 0
        player.earPerk += ((look.earsUp || look.attention == .cursor ? 1 : 0) - player.earPerk) * min(1, Float(dt) * 8)
        player.wagAmplitude = 0.08 + 0.42 * look.wag
        player.wagFrequency = 0.8 + 2.6 * look.wag
        switch look.attention {
        case .none: player.lookTarget = nil
        case .viewer: player.lookTarget = SIMD3(pet.position.x, 0.5, 4)
        case .cursor: player.lookTarget = cursorWorld ?? SIMD3(pet.position.x, 0.5, 4)
        }

        // Side on while walking; partly toward the viewer when resting or paying attention.
        // Turning around passes through facing the viewer, which looks friendlier.
        let target = DogBehavior.yaw(facingRight: behavior.facingRight, face: look.faceViewer)
        let most = DogBehavior.turnSpeed * Float(dt)
        yaw += min(max((target - yaw) * min(1, Float(dt) * 6), -most), most)

        // A few happy bounces.
        var bounce: Float = 0
        if behavior.state == .happy {
            happyTime += dt
            let fade = Float(max(0, 1 - happyTime / 1.4))
            bounce = max(0, sin(Float(happyTime) * 2 * .pi * 1.7)) * 0.035 * fade
        } else {
            happyTime = 0
        }

        // Bouncy trot for playful dogs.
        if behavior.state == .wander || behavior.state == .run {
            trotTime += dt
            bounce += abs(sin(Float(trotTime) * 2 * .pi * 2.2)) * 0.02 * Float(pet.definition.personality.bounce)
        }

        pet.position = SIMD3(behavior.x, behavior.height + bounce, pet.position.z)  // z: see StripRenderer.keepInView
        pet.yaw = yaw
        player.advance(dt)
        player.apply()
    }
}
