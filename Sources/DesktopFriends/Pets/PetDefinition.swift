import Foundation

/// A pet, loaded from `Resources/Pets/<id>/pet.json`.
///
/// Everything that differs between pets lives here or in the model files, so swapping in
/// other models (for example a paid pack in v2) means new files under `Resources/` only.
struct PetDefinition: Decodable, Equatable, Sendable {
    var id: String
    var displayName: String
    /// Folder under `Resources/Models/` that holds `model.usdz` and `model.json`.
    var model: String
    /// Uniform scale from model units to meters.
    var scale: Float
    /// Yaw in degrees that turns the model to face +x, the "walking right" direction.
    var yawToFaceRightDegrees: Float
    /// Semantic state (idle, walk, run, ...) to clip name in the model.
    /// A state with no clip falls back to procedural motion.
    var clips: [String: String]
    var bones: Bones
    /// Material name to `#RRGGBB`. Lets one base model be recolored per breed.
    var colors: [String: String]
    /// Ground speed in meters per second that matches the walk clip at speed 1.
    var walkSpeed: Float

    struct Bones: Decodable, Equatable, Sendable {
        var head: String?
        var tail: [String]
        /// Axis in the pet's own space (x forward, y up) the tail swings around.
        /// [0, 1, 0] swings it side to side. Given in pet space, so it works for any rig.
        var tailWagAxis: [Float]
    }

    static func load(from url: URL) throws -> PetDefinition {
        try JSONDecoder().decode(PetDefinition.self, from: Data(contentsOf: url))
    }
}

/// Clip index written by `tools/convert_pet.py` next to each `model.usdz`.
/// All clips sit end to end on one animation timeline; each clip is a time range of it.
struct ModelIndex: Decodable, Equatable, Sendable {
    struct Clip: Decodable, Equatable, Sendable {
        var name: String
        var start: Double
        var end: Double
        var frames: Int
        var duration: Double { end - start }
    }

    var fps: Double
    var timelineDuration: Double
    var triangles: Int
    /// Same order as RealityKit's `ModelComponent.materials`.
    var materials: [String]
    var joints: [String]
    var clips: [Clip]

    func clip(named name: String) -> Clip? { clips.first { $0.name == name } }

    static func load(from url: URL) throws -> ModelIndex {
        try JSONDecoder().decode(ModelIndex.self, from: Data(contentsOf: url))
    }
}
