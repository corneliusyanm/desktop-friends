import AppKit
import RealityKit

/// A loaded pet: its entities, animation frames and the joints the procedural layer moves.
@MainActor
final class PetModel {
    let definition: PetDefinition
    let index: ModelIndex
    /// Sits on the ground at the pet's position. Its yaw turns the pet left or right.
    let root = Entity()
    /// The skinned model whose joints we drive.
    let skinned: ModelEntity
    let track: PoseTrack
    let tailJoints: [Int]
    let headJoint: Int?
    let tailWagAxis: SIMD3<Float>
    let skeleton: Skeleton
    /// Rotation from skeleton space to the pet's own space (x forward, y up).
    private let skeletonToPet: simd_quatf

    enum LoadError: Error {
        case noSkeleton, noAnimation, jointCountMismatch(model: Int, animation: Int)
    }

    static func load(id: String, resources: URL) async throws -> PetModel {
        let definition = try PetDefinition.load(from: resources.appending(path: "Pets/\(id)/pet.json"))
        let folder = resources.appending(path: "Models/\(definition.model)")
        let index = try ModelIndex.load(from: folder.appending(path: "model.json"))
        let loaded = try await Entity(contentsOf: folder.appending(path: "model.usdz"))
        guard let skinned = loaded.firstSkinnedModel() else { throw LoadError.noSkeleton }
        guard let track = PoseTrack(model: skinned) else { throw LoadError.noAnimation }
        guard track.jointCount == skinned.jointNames.count else {
            throw LoadError.jointCountMismatch(model: skinned.jointNames.count, animation: track.jointCount)
        }
        return PetModel(definition: definition, index: index, loaded: loaded, skinned: skinned, track: track)
    }

    private init(definition: PetDefinition, index: ModelIndex, loaded: Entity, skinned: ModelEntity, track: PoseTrack) {
        self.definition = definition
        self.index = index
        self.skinned = skinned
        self.track = track

        // We drive the joints ourselves, so nothing from the file should play.
        loaded.stopAllAnimations(recursive: true)

        // Fixed turn and scale so that, at root yaw 0, the pet faces +x and is the right size.
        let holder = Entity()
        holder.scale = SIMD3(repeating: definition.scale)
        holder.orientation = simd_quatf(angle: definition.yawToFaceRightDegrees * .pi / 180, axis: [0, 1, 0])
        holder.addChild(loaded)
        root.addChild(holder)

        let names = skinned.jointNames
        func joint(_ name: String) -> Int? {
            // USD export turns "Ear1.L" into "Ear1_L"; joint names are paths like "Body/Back/.../Tail1".
            let wanted = name.replacingOccurrences(of: ".", with: "_")
            return names.firstIndex { $0.split(separator: "/").last.map(String.init) == wanted }
        }
        tailJoints = definition.bones.tail.compactMap(joint)
        headJoint = definition.bones.head.flatMap(joint)
        let axis = definition.bones.tailWagAxis
        tailWagAxis = axis.count == 3 ? simd_normalize(SIMD3(axis[0], axis[1], axis[2])) : [0, 1, 0]
        skeleton = Skeleton(jointNames: names)
        skeletonToPet = skinned.orientation(relativeTo: root)

        recolor()
    }

    /// Turns a joint by `angle` radians around an axis given in the pet's own space.
    /// Used by the procedural layer (tail wag now, head and ears later), so it does not
    /// depend on how a particular rig orients its bones.
    func rotate(joint j: Int, in pose: inout [Transform], by angle: Float, aroundPetAxis axis: SIMD3<Float>) {
        let parent = skeleton.parents[j].map { skeleton.skeletonRotation(of: $0, in: pose) }
            ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let localAxis = simd_normalize((skeletonToPet * parent).inverse.act(axis))
        pose[j].rotation = simd_quatf(angle: angle, axis: localAxis) * pose[j].rotation
    }

    /// Applies `definition.colors` by material name, using the order from `model.json`.
    private func recolor() {
        guard var model = skinned.model else { return }
        for (name, hex) in definition.colors {
            guard let i = index.materials.firstIndex(of: name), i < model.materials.count,
                  var material = model.materials[i] as? PhysicallyBasedMaterial,
                  let color = NSColor(hex: hex)
            else {
                debugLog("recolor: skipped \(name)")
                continue
            }
            material.baseColor = .init(tint: color)
            model.materials[i] = material
        }
        skinned.model = model
    }
}

/// Joint hierarchy, from RealityKit joint paths such as "Body/Back/Torso".
struct Skeleton {
    let parents: [Int?]

    init(jointNames: [String]) {
        var indexByPath: [String: Int] = [:]
        for (i, path) in jointNames.enumerated() { indexByPath[path] = i }
        parents = jointNames.map { path in
            guard let slash = path.lastIndex(of: "/") else { return nil }
            return indexByPath[String(path[..<slash])]
        }
    }

    /// Rotation of joint `j` in skeleton space for the given local pose.
    func skeletonRotation(of j: Int, in pose: [Transform]) -> simd_quatf {
        var rotation = pose[j].rotation
        var parent = parents[j]
        while let p = parent {
            rotation = pose[p].rotation * rotation
            parent = parents[p]
        }
        return rotation
    }
}

extension Entity {
    /// The first model entity in this subtree that has a skeleton.
    func firstSkinnedModel() -> ModelEntity? {
        if let model = self as? ModelEntity, !model.jointNames.isEmpty { return model }
        for child in children {
            if let found = child.firstSkinnedModel() { return found }
        }
        return nil
    }
}

extension NSColor {
    /// Parses `#RRGGBB` as sRGB.
    convenience init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}
