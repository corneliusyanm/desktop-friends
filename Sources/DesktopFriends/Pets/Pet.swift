import Foundation
import Metal
import simd

/// GPU buffers for one model. Shared by every pet that uses the same model.
@MainActor
final class ModelAsset {
    let data: ModelData
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    var indexCount: Int { data.index.indexCount }

    init(data: ModelData, device: MTLDevice) throws {
        guard let vertices = data.vertices.withUnsafeBytes({ raw in
                  raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count, options: .storageModeShared) }
              }),
              let indices = data.indexBytes.withUnsafeBytes({ raw in
                  raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count, options: .storageModeShared) }
              })
        else { throw Pet.LoadError.gpuBuffers }
        self.data = data
        vertexBuffer = vertices
        indexBuffer = indices
    }
}

/// Rig facts for procedural motion, worked out once from the model and pet.json.
struct Rig {
    struct Foot {
        let paw: Int
        let leg: Int
        /// The paw's rest transform seen from the leg joint, so the paw can follow the leg.
        let pawFromLeg: simd_float4x4
    }

    struct Turn {
        let joint: Int
        let axis: SIMD3<Float>
        let radians: Float
    }

    struct Recipe {
        let turns: [Turn]
        let blend: Double
        let sink: Float
        let ground: Bool
        /// Base frame from another clip, if the recipe asks for one.
        let base: (clip: ModelIndex.Clip, time: Double)?
    }

    let parents: [Int]
    let roots: [Int]
    let feet: [Foot]
    let body: Int?
    let head: Int?
    let neck: [Int]
    let tail: [Int]
    let ears: [Int]
    /// Joints panting moves, over any clip.
    let mouth: [(joint: Int, part: MouthPart)]
    /// Moves only the skin of the belly (no joints hang from it).
    let belly: Int?
    enum MouthPart { case jaw, tongue, tip, lid }
    /// Always-on joint turns for the breed's shape.
    let shape: [Turn]
    /// Always-on joint size factors for the breed's shape.
    let sizes: [(joint: Int, factor: Float)]
    let tailWagAxis: SIMD3<Float>
    let recipes: [String: Recipe]
    /// Lowest paw joint height at rest, in model units. Grounding puts paws back here.
    let restFootHeight: Float
    /// Model units per second the feet travel while planted, per state (walk, run).
    let groundSpeeds: [String: Float]
}

/// One pet on screen: its definition, model, current pose and placement.
@MainActor
final class Pet {
    static let maxMaterials = 16

    let definition: PetDefinition
    let asset: ModelAsset
    let track: PoseTrack
    let rig: Rig
    /// Ground position in meters: x along the strip, y up (above 0 while hopping), z toward the viewer.
    var position: SIMD3<Float> = .zero
    /// 0 faces right (+x), -pi faces left, -pi/2 faces the viewer.
    var yaw: Float = 0
    /// Lower is drawn in front when pets overlap. Random per pet, so the stacking is stable.
    var drawOrder = Float.random(in: 0..<1)
    /// Linear RGB per material number (model defaults, recolored by pet.json).
    let materialColors: [SIMD4<Float>]
    /// Where the hair on the face fans out from, in model space.
    let faceCenter: SIMD4<Float>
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
        rig = Self.makeRig(definition: definition, data: data)

        let center = data.index.faceCenter ?? []
        faceCenter = center.count == 3 ? SIMD4(center[0], center[1], center[2], 0) : .zero
        var colors = data.index.materials.map { linearColor(hex: $0.color) ?? SIMD4(0.8, 0.8, 0.8, 1) }
        for (name, hex) in definition.colors {
            if let i = data.index.materialIndex(named: name), let color = linearColor(hex: hex) {
                colors[i] = color
            } else {
                debugLog("recolor: skipped \(name)")
            }
        }
        materialColors = Array((colors + Array(repeating: SIMD4(1, 1, 1, 1), count: Self.maxMaterials)).prefix(Self.maxMaterials))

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

    private static func makeRig(definition: PetDefinition, data: ModelData) -> Rig {
        let index = data.index
        let parents = index.parents
        var restGlobals: [simd_float4x4] = []
        var unused: [simd_float4x4] = []
        computeSkinning(pose: data.restPose, parents: parents, inverseBind: data.inverseBind,
                        globals: &restGlobals, palette: &unused)

        let feet: [Rig.Foot] = (definition.bones.feet ?? []).compactMap { pair in
            guard pair.count == 2, let paw = index.joint(named: pair[0]), let leg = index.joint(named: pair[1]) else {
                debugLog("feet: skipped \(pair)")
                return nil
            }
            return Rig.Foot(paw: paw, leg: leg, pawFromLeg: restGlobals[leg].inverse * restGlobals[paw])
        }

        var recipes: [String: Rig.Recipe] = [:]
        for (name, recipe) in definition.poses {
            let turns = recipe.turns.compactMap { turn -> Rig.Turn? in
                guard let j = index.joint(named: turn.joint), turn.axis.count == 3 else {
                    debugLog("pose \(name): skipped joint \(turn.joint)")
                    return nil
                }
                return Rig.Turn(joint: j, axis: simd_normalize(SIMD3(turn.axis[0], turn.axis[1], turn.axis[2])),
                                radians: turn.degrees * .pi / 180)
            }.sorted { $0.joint < $1.joint }
            let base = recipe.baseClip.flatMap { index.clip(named: $0) }.map { ($0, recipe.baseTime ?? 0) }
            recipes[name] = Rig.Recipe(turns: turns, blend: recipe.blend ?? 0.6, sink: recipe.sink ?? 0,
                                       ground: recipe.ground ?? true, base: base)
        }

        let footIndices = feet.map(\.paw)
        let restFootHeight = footIndices.map { restGlobals[$0].position.y }.min() ?? 0
        var groundSpeeds: [String: Float] = [:]
        for state in ["walk", "trot", "run"] {
            if let look = definition.states[state], let clip = index.clip(named: look.clip),
               let speed = data.groundSpeed(of: clip, feet: footIndices) {
                groundSpeeds[state] = speed
            }
        }

        let axis = definition.bones.tailWagAxis
        return Rig(
            parents: parents,
            roots: parents.indices.filter { parents[$0] < 0 },
            feet: feet,
            body: definition.bones.body.flatMap(index.joint(named:)) ?? parents.firstIndex { $0 < 0 },
            head: definition.bones.head.flatMap(index.joint(named:)),
            neck: (definition.bones.neck ?? []).compactMap(index.joint(named:)),
            tail: definition.bones.tail.compactMap(index.joint(named:)),
            ears: (definition.bones.ears ?? []).compactMap(index.joint(named:)),
            mouth: (definition.bones.mouth ?? []).compactMap { name in
                index.joint(named: name).map { ($0, name == "Jaw" ? .jaw : name == "Tongue1" ? .tongue : name == "Tongue2" ? .tip : .lid) }
            },
            belly: index.joint(named: "Belly"),
            shape: (definition.shape ?? []).compactMap { turn in
                guard let j = index.joint(named: turn.joint), turn.axis.count == 3 else { return nil }
                return Rig.Turn(joint: j, axis: simd_normalize(SIMD3(turn.axis[0], turn.axis[1], turn.axis[2])),
                                radians: turn.degrees * .pi / 180)
            }.sorted { $0.joint < $1.joint },
            sizes: (definition.sizes ?? [:]).compactMap { name, factor in
                index.joint(named: name).map { (joint: $0, factor: factor) }
            },
            tailWagAxis: axis.count == 3 ? simd_normalize(SIMD3(axis[0], axis[1], axis[2])) : [0, 1, 0],
            recipes: recipes,
            restFootHeight: restFootHeight,
            groundSpeeds: groundSpeeds)
    }

    /// Model to world: place, turn, breed stretch, then the fixed model turn and scale.
    var modelMatrix: simd_float4x4 {
        let s = definition.stretch ?? [1, 1, 1]
        let stretch = simd_float4x4(diagonal: SIMD4(s.count == 3 ? s[0] : 1, s.count == 3 ? s[1] : 1, s.count == 3 ? s[2] : 1, 1))
        return .translation(position)
            * .rotation(simd_quatf(angle: yaw, axis: [0, 1, 0]))
            * stretch
            * .rotation(baseRotation)
            * .scale(definition.scale)
    }

    /// Applies the breed's always-on joint turns (for example floppy ears).
    func applyShape(to pose: inout [JointPose]) {
        for turn in rig.shape {
            rotate(joint: turn.joint, in: &pose, by: turn.radians, aroundPetAxis: turn.axis)
        }
        for size in rig.sizes {
            pose[size.joint].scale *= size.factor
        }
    }

    /// Ground speed in meters per second for "walk" or "run": pet.json's value, else measured
    /// from the clip's footfalls, else a safe default.
    func groundSpeed(for state: String) -> Float {
        let configured = state == "run" ? definition.runSpeed : state == "walk" ? definition.walkSpeed : nil
        if let configured { return configured }
        if let measured = rig.groundSpeeds[state], measured > 0 { return measured * definition.scale }
        return state == "run" ? 0.8 : 0.3
    }

    /// Takes a full local pose and computes the skinning palette for the GPU.
    func setPose(_ pose: [JointPose]) {
        computeSkinning(pose: pose, parents: rig.parents, inverseBind: asset.data.inverseBind,
                        globals: &globals, palette: &palette)
    }

    // MARK: Procedural motion

    /// Turns a joint by `angle` radians around an axis given in the pet's own space (x forward,
    /// y up). Works on any rig because the axis is converted to the joint's parent space.
    func rotate(joint j: Int, in pose: inout [JointPose], by angle: Float, aroundPetAxis axis: SIMD3<Float>) {
        var parentRotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        var p = rig.parents[j]
        while p >= 0 {
            parentRotation = pose[p].rotation * parentRotation
            p = rig.parents[p]
        }
        let localAxis = simd_normalize((baseRotation * parentRotation).inverse.act(axis))
        pose[j].rotation = simd_quatf(angle: angle, axis: localAxis) * pose[j].rotation
    }

    /// Applies a procedural pose on top of `pose`. `weight` 0...1 blends it in.
    func apply(_ recipe: Rig.Recipe, weight: Float, to pose: inout [JointPose]) {
        guard weight > 0 else { return }
        for turn in recipe.turns {
            rotate(joint: turn.joint, in: &pose, by: turn.radians * weight, aroundPetAxis: turn.axis)
        }
        feetFollowLegs(&pose, weight: weight)
        if recipe.ground { ground(&pose, weight: weight, sink: recipe.sink) }
    }

    /// Moves free paw joints (IK style rigs) to where their legs now end.
    private func feetFollowLegs(_ pose: inout [JointPose], weight: Float) {
        guard !rig.feet.isEmpty else { return }
        let g = globalTransforms(pose)
        for foot in rig.feet {
            let target = g[foot.leg] * foot.pawFromLeg
            let parent = rig.parents[foot.paw]
            let local = parent >= 0 ? g[parent].inverse * target : target
            pose[foot.paw] = JointPose.mix(pose[foot.paw], JointPose(matrix: local), weight)
        }
    }

    /// Shifts the whole pet up or down so the lowest paw is at its standing height again.
    private func ground(_ pose: inout [JointPose], weight: Float, sink: Float) {
        guard !rig.feet.isEmpty else { return }
        let g = globalTransforms(pose)
        let lowest = rig.feet.map { g[$0.paw].position.y }.min() ?? rig.restFootHeight
        let shift = (rig.restFootHeight - lowest - sink / definition.scale) * weight
        for root in rig.roots {
            pose[root].translation.y += shift
        }
    }

    /// Turns neck and head toward a world point. `weight` 0...1 blends it in.
    func look(at target: SIMD3<Float>, weight: Float, in pose: inout [JointPose]) {
        guard weight > 0, let head = rig.head else { return }
        let g = globalTransforms(pose)
        let head4 = modelMatrix * SIMD4(g[head].position, 1)
        let toTarget = simd_quatf(angle: -yaw, axis: [0, 1, 0]).act(target - SIMD3(head4.x, head4.y, head4.z))
        let turn = min(max(atan2(-toTarget.z, toTarget.x), -1.2), 1.2)
        let pitch = min(max(atan2(toTarget.y, simd_length(SIMD2(toTarget.x, toTarget.z))), -0.45), 0.28)  // further up, a shut mouth looks like a frown
        let chain = rig.neck + [head]
        let share = weight / Float(chain.count)
        let lateral = simd_quatf(angle: turn * weight, axis: [0, 1, 0]).act(SIMD3<Float>(0, 0, 1))
        for j in chain {
            rotate(joint: j, in: &pose, by: turn * share, aroundPetAxis: [0, 1, 0])
            rotate(joint: j, in: &pose, by: pitch * share, aroundPetAxis: lateral)
        }
    }

    /// Global (model space) transforms for a pose, without the GPU palette.
    private func globalTransforms(_ pose: [JointPose]) -> [simd_float4x4] {
        var g = [simd_float4x4](repeating: matrix_identity_float4x4, count: pose.count)
        for j in pose.indices {
            let parent = rig.parents[j]
            g[j] = parent >= 0 ? g[parent] * pose[j].matrix : pose[j].matrix
        }
        return g
    }

    /// How far the head leaned to the pet's right in the last pose (radians).
    var headRoll: Double {
        guard let head = rig.head else { return 0 }
        let up = globals[head].columns.1
        return Double(atan2(up.z, up.y))
    }

    /// World position of the head joint (hearts start here).
    var headWorldPosition: SIMD3<Float> {
        let local = rig.head.map { globals[$0].position } ?? SIMD3<Float>(0, 0, 0)
        let w = modelMatrix * SIMD4(local, 1)
        return SIMD3(w.x, w.y, w.z)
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

extension ModelData {
    /// How fast the planted feet slide back during a clip, in model units per second. An
    /// in-place walk moves planted paws backward at exactly the speed the pet should move
    /// forward, so matching it stops foot sliding.
    func groundSpeed(of clip: ModelIndex.Clip, feet: [Int]) -> Float? {
        guard !feet.isEmpty, clip.frames > 2 else { return nil }
        let height = index.bounds.max[1] - index.bounds.min[1]
        let first = Int((clip.start * index.fps).rounded())
        var tracks = [[SIMD3<Float>]](repeating: [], count: feet.count)
        var globals: [simd_float4x4] = []
        var unused: [simd_float4x4] = []
        for f in first..<min(first + clip.frames, frameCount) {
            computeSkinning(pose: Array(frame(f)), parents: index.parents, inverseBind: inverseBind,
                            globals: &globals, palette: &unused)
            for (k, foot) in feet.enumerated() { tracks[k].append(globals[foot].position) }
        }
        var speeds: [Float] = []
        for track in tracks {
            let floor = track.map(\.y).min() ?? 0
            for i in 1..<track.count where track[i].y < floor + height * 0.02 && track[i - 1].y < floor + height * 0.02 {
                let step = SIMD2(track[i].x - track[i - 1].x, track[i].z - track[i - 1].z)
                speeds.append(simd_length(step) * Float(index.fps))
            }
        }
        guard !speeds.isEmpty else { return nil }
        return speeds.sorted()[speeds.count / 2]
    }
}

extension JointPose {
    /// Splits a transform with uniform-ish scale and no shear back into its parts.
    init(matrix m: simd_float4x4) {
        let c0 = SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let c1 = SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let c2 = SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let s = SIMD3(simd_length(c0), simd_length(c1), simd_length(c2))
        let r = simd_float3x3(c0 / s.x, c1 / s.y, c2 / s.z)
        self.init(translation: m.position, rotation: simd_normalize(simd_quatf(r)), scale: s)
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
