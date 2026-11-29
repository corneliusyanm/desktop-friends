import Foundation
import simd

/// A converted model read from `model.json` and `model.bin` (CPU side, no GPU objects,
/// so tests can load it). Layout is documented in `tools/convert_pet.py`.
struct ModelData: Sendable {
    static let vertexStride = 52
    static let maxJoints = 64

    let index: ModelIndex
    /// Raw interleaved vertices, `vertexStride` bytes each.
    let vertices: Data
    let indices: [UInt32]
    let inverseBind: [simd_float4x4]
    let restPose: [JointPose]
    /// `frameCount * jointCount` poses, frame by frame.
    let frames: [JointPose]
    /// Joints that skin at least one vertex (helper joints like IK targets are left out).
    let skinningJoints: [Int]

    var jointCount: Int { index.joints.count }
    var frameCount: Int { index.frameCount }

    enum LoadError: Error, Equatable {
        case badMagic, badSize(expected: Int, actual: Int), countMismatch(String), badParents, tooManyJoints(Int)
    }

    static func load(from folder: URL) throws -> ModelData {
        let index = try ModelIndex.load(from: folder.appending(path: "model.json"))
        let data = try Data(contentsOf: folder.appending(path: "model.bin"))
        return try ModelData(index: index, binary: data)
    }

    init(index: ModelIndex, binary data: Data) throws {
        guard data.count >= 24, data.prefix(4) == Data("DFM1".utf8) else { throw LoadError.badMagic }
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

        func poses(_ values: [Float]) -> [JointPose] {
            Swift.stride(from: 0, to: values.count, by: 10).map { i in
                JointPose(
                    translation: SIMD3(values[i], values[i + 1], values[i + 2]),
                    rotation: simd_normalize(simd_quatf(ix: values[i + 3], iy: values[i + 4], iz: values[i + 5], r: values[i + 6])),
                    scale: SIMD3(values[i + 7], values[i + 8], values[i + 9]))
            }
        }
        restPose = poses(floats(offset, jointCount * 10))
        offset += jointCount * 40
        frames = poses(floats(offset, frameCount * jointCount * 10))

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
    }

    /// Pose of every joint at a timeline frame.
    func frame(_ f: Int) -> ArraySlice<JointPose> {
        let start = f * jointCount
        return frames[start..<(start + jointCount)]
    }
}
