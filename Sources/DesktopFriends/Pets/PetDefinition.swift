import Foundation

/// A pet, loaded from `Resources/Pets/<id>/pet.json`.
///
/// Everything that differs between pets lives here or in the model files, so swapping in
/// other models (for example a paid pack in v2) means new files under `Resources/` only.
struct PetDefinition: Decodable, Equatable, Sendable {
    var id: String
    var displayName: String
    /// Folder under `Resources/Models/` that holds `model.json` and `model.bin`.
    var model: String
    /// Uniform scale from model units to meters.
    var scale: Float
    /// Yaw in degrees that turns the model to face +x, the "walking right" direction.
    var yawToFaceRightDegrees: Float
    /// What each semantic state (idle, walk, sit, ...) looks like. A state may use a clip,
    /// a part of a clip, a procedural pose on top of a clip, or a mix.
    var states: [String: StateLook]
    /// Procedural poses for states the model has no clip for (sit, lie, sleep, ...).
    var poses: [String: PoseRecipe]
    var bones: Bones
    /// Material name to `#RRGGBB`. Lets one base model be recolored per breed.
    var colors: [String: String]
    /// Ground speeds in meters per second. Leave out to measure them from the clip's footfalls,
    /// which keeps paws from sliding.
    var walkSpeed: Float?
    var runSpeed: Float?
    var personality: Personality
    /// Stretch in pet space [length, height, width], for breed shapes (a corgi is long and low).
    var stretch: [Float]?
    /// Joint turns that are always on, for breed shapes (floppy ears).
    var shape: [PoseRecipe.Turn]?
    /// Joint name to size factor, always on (bigger ears, a small tail). Children scale along.
    var sizes: [String: Float]?
    /// Sound files in `Resources/Sounds/` by event ("bark"). Optional; missing means silent.
    var sounds: [String: String]?

    struct StateLook: Decodable, Equatable, Sendable {
        /// Clip name in the model.
        var clip: String
        /// Optional part of the clip, in seconds from its start.
        var from: Double?
        var to: Double?
        var loop: Bool?
        var speed: Double?
        /// Clip played once before `clip` (for example sitting down before sitting).
        var intro: String?
        /// Intro clips by the state that came before (wins over `intro`), for example
        /// `{"sit": "SitUp"}` on idle.
        var introAfter: [String: String]?
        /// Name of a procedural pose (see `poses`) applied on top of the clip.
        var pose: String?
    }

    /// Joint turns in the pet's own space (x forward, y up, z to its right), applied on top of a
    /// clip. Feet listed in `Bones.feet` then follow their legs, and the pet is put back on the
    /// ground.
    struct PoseRecipe: Decodable, Equatable, Sendable {
        struct Turn: Decodable, Equatable, Sendable {
            var joint: String
            var axis: [Float]
            var degrees: Float
        }

        var turns: [Turn]
        /// Seconds to blend into and out of the pose.
        var blend: Double?
        /// Extra drop in meters after grounding (for example to rest the belly on the floor).
        var sink: Float?
        /// Put the pet back on the ground (default true). Off for poses in the air.
        var ground: Bool?
        /// Use a frame of another clip as the base instead (seconds from that clip's start).
        var baseClip: String?
        var baseTime: Double?
    }

    struct Bones: Decodable, Equatable, Sendable {
        /// The joint that carries the whole body (shaking, swaying). Default: the first root.
        var body: String?
        var head: String?
        /// Neck joints from the body outward. Head turns are shared across these and the head.
        var neck: [String]?
        var tail: [String]
        /// Axis in pet space the tail swings around. [0, 1, 0] swings it side to side.
        var tailWagAxis: [Float]
        /// Ear joints (their bases), perked when the pet is alert.
        var ears: [String]?
        /// Paw joints that are not children of their legs (IK style rigs), each with the leg
        /// joint it follows in procedural poses: [paw, leg].
        var feet: [[String]]?
    }

    /// How a pet tends to behave. All values 0 to 1; 0.5 is average.
    struct Personality: Decodable, Equatable, Sendable {
        /// Likes to sit and lie instead of walking.
        var restfulness: Double = 0.5
        /// Chance of a short run instead of a walk.
        var zoomies: Double = 0.1
        /// How far across the screen it wanders.
        var roaming: Double = 0.6
        /// How quickly it gets tired and how long it sleeps.
        var sleepiness: Double = 0.5
        /// Stops to watch the cursor when it is near.
        var curiosity: Double = 0.6
        /// Comes over to the cursor and enjoys petting more.
        var affection: Double = 0.3
        /// Bouncy trot (0 = none).
        var bounce: Double = 0
        /// How big the bark is (1 = normal).
        var drama: Double = 1
        /// Chance to do its own little thing when it sits down (needs a "sitHabit" state): the Shiba
        /// cleans a paw like a cat, the Golden offers you one.
        var sitHabit: Double = 0

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let defaults = Personality()
            restfulness = try c.decodeIfPresent(Double.self, forKey: .restfulness) ?? defaults.restfulness
            zoomies = try c.decodeIfPresent(Double.self, forKey: .zoomies) ?? defaults.zoomies
            roaming = try c.decodeIfPresent(Double.self, forKey: .roaming) ?? defaults.roaming
            sleepiness = try c.decodeIfPresent(Double.self, forKey: .sleepiness) ?? defaults.sleepiness
            curiosity = try c.decodeIfPresent(Double.self, forKey: .curiosity) ?? defaults.curiosity
            affection = try c.decodeIfPresent(Double.self, forKey: .affection) ?? defaults.affection
            bounce = try c.decodeIfPresent(Double.self, forKey: .bounce) ?? defaults.bounce
            drama = try c.decodeIfPresent(Double.self, forKey: .drama) ?? defaults.drama
            sitHabit = try c.decodeIfPresent(Double.self, forKey: .sitHabit) ?? defaults.sitHabit
        }

        private enum CodingKeys: String, CodingKey {
            case restfulness, zoomies, roaming, sleepiness, curiosity, affection, bounce, drama, sitHabit
        }
    }

    static func load(from url: URL) throws -> PetDefinition {
        try JSONDecoder().decode(PetDefinition.self, from: Data(contentsOf: url))
    }
}

/// `model.json`, written by `tools/convert_pet.py` next to `model.bin`.
/// All clips sit end to end on one timeline; each clip is a time range of it.
struct ModelIndex: Decodable, Equatable, Sendable {
    struct Clip: Decodable, Equatable, Sendable {
        var name: String
        var start: Double
        var end: Double
        var frames: Int
        var duration: Double { end - start }
    }

    struct Material: Decodable, Equatable, Sendable {
        var name: String
        /// Default color as `#RRGGBB` (sRGB).
        var color: String
    }

    struct Bounds: Decodable, Equatable, Sendable {
        var min: [Float]
        var max: [Float]
    }

    var format: String
    var version: Int
    var fps: Double
    var frameCount: Int
    var timelineDuration: Double
    var vertexCount: Int
    var indexCount: Int
    var triangles: Int
    var bounds: Bounds
    /// Index matches the material number stored with each vertex.
    var materials: [Material]
    /// Parents first. `parents[j]` is -1 for a root.
    var joints: [String]
    var parents: [Int]
    var clips: [Clip]

    func clip(named name: String) -> Clip? { clips.first { $0.name == name } }

    func materialIndex(named name: String) -> Int? { materials.firstIndex { $0.name == name } }

    /// Joint index by name. Dots and underscores match each other ("Ear1.L" == "Ear1_L").
    func joint(named name: String) -> Int? {
        let wanted = name.replacingOccurrences(of: ".", with: "_")
        return joints.firstIndex { $0.replacingOccurrences(of: ".", with: "_") == wanted }
    }

    static func load(from url: URL) throws -> ModelIndex {
        try JSONDecoder().decode(ModelIndex.self, from: Data(contentsOf: url))
    }
}
