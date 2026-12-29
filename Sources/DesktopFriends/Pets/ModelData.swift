import Foundation
import simd

/// A converted model read from `model.json` and `model.bin` (CPU side, no GPU objects,
/// so tests can load it). Layout is documented in `tools/convert_pet.py`.
struct ModelData: Sendable {
    static let vertexStride = 56
    static let maxJoints = 64

    let index: ModelIndex
    /// Raw interleaved vertices, `vertexStride` bytes each.
    let vertices: Data
    let indices: [UInt32]
    let inverseBind: [simd_float4x4]
    let restPose: [JointPose]
    /// Every joint's pose in every frame, 10 numbers each (translation, rotation xyzw, scale).
    /// Half precision: this is the biggest thing we keep in memory, and at the size dogs are
    /// drawn the rounding is about a twentieth of a point.
    let frames: [Float16]
    /// Joints that skin at least one vertex (helper joints like IK targets are left out).
    let skinningJoints: [Int]
    /// Hit shape: one capsule per joint that moves vertices, fitted to those vertices and stored
    /// in the joint's own space so it follows the pose. Units are model units.
    let hitCapsules: [HitCapsule]

    struct HitCapsule: Equatable, Sendable {
        let joint: Int
        let start: SIMD3<Float>
        let end: SIMD3<Float>
        let radius: Float
    }

    var jointCount: Int { index.joints.count }
    var frameCount: Int { index.frameCount }

    enum LoadError: Error, Equatable {
        case badMagic, badSize(expected: Int, actual: Int), countMismatch(String), badParents, tooManyJoints(Int)
    }

    static func load(from folder: URL) throws -> ModelData {
        let index = try ModelIndex.load(from: folder.appending(path: "model.json"))
        let data = try Data(contentsOf: folder.appending(path: "model.bin"), options: .mappedIfSafe)
        return try ModelData(index: index, binary: data)
    }

    init(index: ModelIndex, binary data: Data) throws {
        guard data.count >= 24, data.prefix(4) == Data("DFM2".utf8) else { throw LoadError.badMagic }
        func u32(_ offset: Int) -> Int {
            Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) })
        }
        let vertexCount = u32(4), indexCount = u32(8), jointCount = u32(12), frameCount = u32(16), vertexStride = u32(20)
        guard vertexStride == Self.vertexStride, vertexCount == index.vertexCount, indexCount == index.indexCount,
              jointCount == index.joints.count, frameCount == index.frameCount, index.parents.count == jointCount
        else { throw LoadError.countMismatch("header and model.json disagree") }
        guard jointCount <= Self.maxJoints else { throw LoadError.tooManyJoints(jointCount) }
        guard index.parents.enumerated().allSatisfy({ $0.element < $0.offset }) else { throw LoadError.badParents }

        let vertexBytes = vertexCount * vertexStride
        let expected = 24 + vertexBytes + indexCount * 4 + jointCount * 64 + jointCount * 40 + frameCount * jointCount * 40
        guard data.count == expected else { throw LoadError.badSize(expected: expected, actual: data.count) }

        var offset = 24
        vertices = data.subdata(in: offset..<(offset + vertexBytes))
        offset += vertexBytes

        indices = data.withUnsafeBytes { raw in
            (0..<indexCount).map { raw.loadUnaligned(fromByteOffset: offset + $0 * 4, as: UInt32.self) }
        }
        offset += indexCount * 4

        let floats: (Int, Int) -> [Float] = { start, count in
            data.withUnsafeBytes { raw in
                (0..<count).map { raw.loadUnaligned(fromByteOffset: start + $0 * 4, as: Float.self) }
            }
        }
        let matrices = floats(offset, jointCount * 16)
        inverseBind = (0..<jointCount).map { j -> simd_float4x4 in
            let base = j * 16
            func column(_ c: Int) -> SIMD4<Float> {
                let i = base + c * 4
                return SIMD4<Float>(matrices[i], matrices[i + 1], matrices[i + 2], matrices[i + 3])
            }
            return simd_float4x4(column(0), column(1), column(2), column(3))
        }
        offset += jointCount * 64

        /// Reads poses straight into an array of exactly the right size.
        func poses(at start: Int, count: Int) -> [JointPose] {
            data.withUnsafeBytes { raw in
                [JointPose](unsafeUninitializedCapacity: count) { buffer, filled in
                    for i in 0..<count {
                        func v(_ k: Int) -> Float { raw.loadUnaligned(fromByteOffset: start + i * 40 + k * 4, as: Float.self) }
                        (buffer.baseAddress! + i).initialize(to: JointPose(
                            translation: SIMD3(v(0), v(1), v(2)),
                            rotation: simd_normalize(simd_quatf(ix: v(3), iy: v(4), iz: v(5), r: v(6))),
                            scale: SIMD3(v(7), v(8), v(9))))
                    }
                    filled = count
                }
            }
        }
        restPose = poses(at: offset, count: jointCount)
        offset += jointCount * 40
        frames = data.withUnsafeBytes { raw in
            [Float16](unsafeUninitializedCapacity: frameCount * jointCount * 10) { buffer, filled in
                for i in 0..<(frameCount * jointCount * 10) {
                    (buffer.baseAddress! + i).initialize(to: Float16(raw.loadUnaligned(fromByteOffset: offset + i * 4, as: Float.self)))
                }
                filled = frameCount * jointCount * 10
            }
        }

        // Which joints actually move vertices (weights at byte 24, joint numbers at byte 40).
        var used = Set<Int>()
        vertices.withUnsafeBytes { raw in
            for v in 0..<vertexCount {
                let base = v * vertexStride
                for k in 0..<4 {
                    let weight = raw.loadUnaligned(fromByteOffset: base + 24 + k * 4, as: Float.self)
                    if weight > 0.01 {
                        used.insert(Int(raw.loadUnaligned(fromByteOffset: base + 40 + k * 2, as: UInt16.self)))
                    }
                }
            }
        }
        skinningJoints = used.sorted()
        self.index = index
        hitCapsules = Self.makeHitCapsules(vertices: vertices, count: vertexCount, stride: vertexStride,
                                           restPose: restPose, inverseBind: inverseBind, parents: index.parents)
    }

    /// For each joint: take the vertices it moves most, run a line from the joint toward their
    /// middle, keep the part of that line the vertices span (10th to 90th percentile), and use
    /// the 75th percentile distance to it as the radius.
    private static func makeHitCapsules(vertices: Data, count: Int, stride: Int, restPose: [JointPose],
                                        inverseBind: [simd_float4x4], parents: [Int]) -> [HitCapsule] {
        var globals: [simd_float4x4] = []
        var unused: [simd_float4x4] = []
        computeSkinning(pose: restPose, parents: parents, inverseBind: inverseBind, globals: &globals, palette: &unused)
        var byJoint = [[SIMD3<Float>]](repeating: [], count: parents.count)
        vertices.withUnsafeBytes { raw in
            for v in 0..<count {
                let base = v * stride
                var best: Float = 0
                var owner = -1
                for k in 0..<4 {
                    let w = raw.loadUnaligned(fromByteOffset: base + 24 + k * 4, as: Float.self)
                    if w > best {
                        best = w
                        owner = Int(raw.loadUnaligned(fromByteOffset: base + 40 + k * 2, as: UInt16.self))
                    }
                }
                guard owner >= 0, owner < parents.count else { continue }
                byJoint[owner].append(SIMD3(raw.loadUnaligned(fromByteOffset: base, as: Float.self),
                                            raw.loadUnaligned(fromByteOffset: base + 4, as: Float.self),
                                            raw.loadUnaligned(fromByteOffset: base + 8, as: Float.self)))
            }
        }
        func percentile(_ values: [Float], _ q: Float) -> Float {
            let sorted = values.sorted()
            return sorted[Int(Float(sorted.count - 1) * q)]
        }
        return parents.indices.compactMap { j in
            let points = byJoint[j]
            guard points.count >= 3 else { return nil }
            let origin = globals[j].position
            let middle = points.reduce(SIMD3<Float>.zero, +) / Float(points.count)
            let toMiddle = middle - origin
            let axis = simd_length(toMiddle) > 1e-5 ? simd_normalize(toMiddle) : SIMD3<Float>(0, 1, 0)
            let along = points.map { simd_dot($0 - origin, axis) }
            let a = origin + axis * percentile(along, 0.1)
            let b = origin + axis * percentile(along, 0.9)
            let radius = percentile(points.map { segmentDistance($0, a, b) }, 0.75)
            let toLocal = globals[j].inverse
            func local(_ p: SIMD3<Float>) -> SIMD3<Float> {
                let l = toLocal * SIMD4(p, 1)
                return SIMD3(l.x, l.y, l.z)
            }
            return HitCapsule(joint: j, start: local(a), end: local(b), radius: radius)
        }
    }

    static func segmentDistance(_ p: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let ab = b - a
        let length2 = simd_length_squared(ab)
        let t = length2 > 0 ? min(max(simd_dot(p - a, ab) / length2, 0), 1) : 0
        return simd_distance(p, a + ab * t)
    }

    /// Pose of one joint at a timeline frame.
    func pose(frame f: Int, joint j: Int) -> JointPose {
        let i = (f * jointCount + j) * 10
        func v(_ k: Int) -> Float { Float(frames[i + k]) }
        return JointPose(translation: SIMD3(v(0), v(1), v(2)),
                         rotation: simd_normalize(simd_quatf(ix: v(3), iy: v(4), iz: v(5), r: v(6))),
                         scale: SIMD3(v(7), v(8), v(9)))
    }

    /// Pose of every joint at a timeline frame.
    func frame(_ f: Int) -> [JointPose] { (0..<jointCount).map { pose(frame: f, joint: $0) } }
}
