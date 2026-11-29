import Foundation
import Metal
import simd

/// GPU buffers for one model. Shared by every pet that uses the same model.
@MainActor
final class ModelAsset {
    let data: ModelData
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    var indexCount: Int { data.indices.count }

    init(data: ModelData, device: MTLDevice) throws {
        guard let vertices = data.vertices.withUnsafeBytes({ raw in
                  raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count, options: .storageModeShared) }
              }),
              let indices = data.indices.withUnsafeBytes({ raw in
                  raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count, options: .storageModeShared) }
              })
        else { throw Pet.LoadError.gpuBuffers }
        self.data = data
        vertexBuffer = vertices
        indexBuffer = indices
    }
}

/// One pet on screen: its definition, model, current pose and placement.
@MainActor
final class Pet {
    static let maxMaterials = 16

    let definition: PetDefinition
    let asset: ModelAsset
    let track: PoseTrack
    /// Ground position in meters: x along the strip, y up (above 0 while hopping), z toward the viewer.
    var position: SIMD3<Float> = .zero
    /// 0 faces right (+x), -pi faces left, -pi/2 faces the viewer.
    var yaw: Float = 0
    /// Linear RGB per material number (model defaults, recolored by pet.json).
    let materialColors: [SIMD4<Float>]
    let tailJoints: [Int]
    let headJoint: Int?
    let tailWagAxis: SIMD3<Float>
    /// Blob shadow: center offset and half size in pet space (meters, y ignored).
    let shadowCenter: SIMD3<Float>
    let shadowHalfSize: SIMD2<Float>

    private(set) var palette: [simd_float4x4] = []
    private(set) var globals: [simd_float4x4] = []
    /// Model space to pet space: the fixed turn that makes the model face +x.
    private let baseRotation: simd_quatf

    enum LoadError: Error {
        case gpuBuffers
    }

    static func load(id: String, resources: URL, device: MTLDevice) throws -> Pet {
        let definition = try PetDefinition.load(from: resources.appending(path: "Pets/\(id)/pet.json"))
        let data = try ModelData.load(from: resources.appending(path: "Models/\(definition.model)"))
        return Pet(definition: definition, asset: try ModelAsset(data: data, device: device))
    }

    init(definition: PetDefinition, asset: ModelAsset) {
        self.definition = definition
        self.asset = asset
        let data = asset.data
        track = PoseTrack(model: data)
        baseRotation = simd_quatf(angle: definition.yawToFaceRightDegrees * .pi / 180, axis: [0, 1, 0])

        var colors = data.index.materials.map { linearColor(hex: $0.color) ?? SIMD4(0.8, 0.8, 0.8, 1) }
        for (name, hex) in definition.colors {
            if let i = data.index.materialIndex(named: name), let color = linearColor(hex: hex) {
                colors[i] = color
            } else {
                debugLog("recolor: skipped \(name)")
            }
        }
        materialColors = Array((colors + Array(repeating: SIMD4(1, 1, 1, 1), count: Self.maxMaterials)).prefix(Self.maxMaterials))

        func joint(_ name: String) -> Int? {
            let wanted = name.replacingOccurrences(of: ".", with: "_")
            return data.index.joints.firstIndex { $0.replacingOccurrences(of: ".", with: "_") == wanted }
        }
        tailJoints = definition.bones.tail.compactMap(joint)
        headJoint = definition.bones.head.flatMap(joint)
        let axis = definition.bones.tailWagAxis
        tailWagAxis = axis.count == 3 ? simd_normalize(SIMD3(axis[0], axis[1], axis[2])) : [0, 1, 0]

        // Shadow from the model's rest bounds, turned into pet space.
        let lo = data.index.bounds.min, hi = data.index.bounds.max
        var minP = SIMD3<Float>(repeating: .infinity), maxP = SIMD3<Float>(repeating: -.infinity)
        for i in 0..<8 {
            let corner = SIMD3<Float>(i & 1 == 0 ? lo[0] : hi[0], i & 2 == 0 ? lo[1] : hi[1], i & 4 == 0 ? lo[2] : hi[2])
            let p = baseRotation.act(corner) * definition.scale
            minP = simd_min(minP, p)
            maxP = simd_max(maxP, p)
        }
        shadowCenter = SIMD3((minP.x + maxP.x) / 2, 0, (minP.z + maxP.z) / 2)
        shadowHalfSize = SIMD2(max((maxP.x - minP.x) / 2 * 0.95, 0.1), max((maxP.z - minP.z) / 2 * 1.6, 0.09))

        setPose(data.restPose)
    }

    /// Model to world: place, turn, then the fixed model turn and scale.
    var modelMatrix: simd_float4x4 {
        .translation(position)
            * .rotation(simd_quatf(angle: yaw, axis: [0, 1, 0]))
            * .rotation(baseRotation)
            * .scale(definition.scale)
    }

    /// Takes a full local pose and computes the skinning palette for the GPU.
    func setPose(_ pose: [JointPose]) {
        computeSkinning(pose: pose, parents: asset.data.index.parents, inverseBind: asset.data.inverseBind,
                        globals: &globals, palette: &palette)
    }

    /// Turns a joint by `angle` radians around an axis given in the pet's own space (x forward,
    /// y up). The procedural layer uses this (tail now, head and ears later), so it does not
    /// depend on how a particular rig orients its bones.
    func rotate(joint j: Int, in pose: inout [JointPose], by angle: Float, aroundPetAxis axis: SIMD3<Float>) {
        let parents = asset.data.index.parents
        var parentRotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        var p = parents[j]
        while p >= 0 {
            parentRotation = pose[p].rotation * parentRotation
            p = parents[p]
        }
        let localAxis = simd_normalize((baseRotation * parentRotation).inverse.act(axis))
        pose[j].rotation = simd_quatf(angle: angle, axis: localAxis) * pose[j].rotation
    }

    /// World positions of the joints that move the mesh (for hit testing).
    func skinningJointPositions() -> [SIMD3<Float>] {
        let model = modelMatrix
        return asset.data.skinningJoints.map { j in
            let p = model * SIMD4(globals[j].position, 1)
            return SIMD3(p.x, p.y, p.z)
        }
    }
}

/// `#RRGGBB` (sRGB) to linear RGBA for the shaders.
func linearColor(hex: String) -> SIMD4<Float>? {
    let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
    func linear(_ byte: UInt32) -> Float {
        let c = Float(byte) / 255
        return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }
    return SIMD4(linear((value >> 16) & 0xFF), linear((value >> 8) & 0xFF), linear(value & 0xFF), 1)
}
