import RealityKit

/// Tiny behavior loop for the M0 spike: walk to a spot, stand idle, sometimes rest
/// (rest pauses rendering). The full state machine replaces this in M1.
@MainActor
final class SpikeBrain {
    enum Activity: Equatable {
        case walking(target: Float)
        case idle
        case resting
    }

    let pet: PetModel
    let player: PosePlayer
    /// Meters each side of the strip center the pet may walk to.
    var halfRange: Float = 1

    private(set) var activity: Activity = .idle
    private var activityTime: Double = 0
    private var activityLength: Double = 2
    private var x: Float = 0
    private var yaw: Float = 0
    private var facingRight = true
    private var walksDone = 0
    private var hopHeight: Float = 0
    private var hopVelocity: Float = 0
    private let mode = DebugOptions.spikeMode

    init(pet: PetModel) {
        self.pet = pet
        player = PosePlayer(pet: pet)
        switch mode {
        case "walk": walkSomewhere()
        case "rest": begin(.resting, length: .infinity)
        case "idle": begin(.idle, length: .infinity)
        default: begin(.idle, length: 2)
        }
    }

    /// Frame rate this moment needs. 0 means nothing moves, so rendering can stop.
    var preferredFPS: Int {
        if hopHeight > 0 || hopVelocity > 0 { return DebugOptions.walkFPS }
        switch activity {
        case .walking: return DebugOptions.walkFPS
        case .idle: return DebugOptions.idleFPS
        case .resting: return 0
        }
    }

    /// Seconds until the activity changes on its own (used to wake from a paused render).
    var secondsUntilChange: Double { max(0, activityLength - activityTime) }

    func update(_ dt: Double) {
        activityTime += dt
        switch activity {
        case .walking(let target):
            let step = pet.definition.walkSpeed * Float(dt)
            if abs(target - x) <= step {
                x = target
                finishWalk()
            } else {
                x += target > x ? step : -step
            }
        case .idle, .resting:
            if activityTime >= activityLength { walkSomewhere() }
        }

        if hopHeight > 0 || hopVelocity > 0 {
            hopVelocity -= 9.8 * Float(dt)
            hopHeight = max(0, hopHeight + hopVelocity * Float(dt))
            if hopHeight == 0 { hopVelocity = 0 }
        }

        // Turn through facing the camera (yaw -90 degrees), which looks friendlier.
        let targetYaw: Float = facingRight ? 0 : -.pi
        yaw += (targetYaw - yaw) * min(1, Float(dt) * 7)
        pet.root.position = [x, hopHeight, 0]
        pet.root.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])

        player.advance(dt)
        player.apply()
    }

    /// Accounts for time that passed while rendering was paused.
    func skip(_ seconds: Double) {
        activityTime += seconds
    }

    /// Small hop, used as click feedback in the spike.
    func hop() {
        if hopHeight == 0 { hopVelocity = 1.3 }
    }

    private func finishWalk() {
        walksDone += 1
        if mode == "walk" {
            walkSomewhere()
        } else if walksDone % 3 == 0 {
            begin(.resting, length: 6)
        } else {
            begin(.idle, length: 4)
        }
    }

    private func walkSomewhere() {
        var target = Float.random(in: -halfRange...halfRange)
        if abs(target - x) < 0.4 { target = x > 0 ? -halfRange * 0.7 : halfRange * 0.7 }
        facingRight = target > x
        begin(.walking(target: target), length: .infinity)
    }

    private func begin(_ next: Activity, length: Double) {
        activity = next
        activityTime = 0
        activityLength = length
        switch next {
        case .walking: player.play(state: "walk", fade: 0.25)
        case .idle, .resting: player.play(state: "idle", fade: 0.35)
        }
    }
}
