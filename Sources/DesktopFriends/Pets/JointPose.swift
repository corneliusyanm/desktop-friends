import simd

/// One joint's transform relative to its parent: scale first, then rotation, then translation.
struct JointPose: Equatable, Sendable {
    var translation: SIMD3<Float>
    var rotation: simd_quatf
    var scale: SIMD3<Float>

    static let identity = JointPose(
        translation: .zero, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), scale: .one)

    var matrix: simd_float4x4 {
        let r = simd_float3x3(rotation)
        return simd_float4x4(
            SIMD4(r.columns.0 * scale.x, 0),
            SIMD4(r.columns.1 * scale.y, 0),
            SIMD4(r.columns.2 * scale.z, 0),
            SIMD4(translation, 1)
        )
    }

    static func mix(_ a: JointPose, _ b: JointPose, _ w: Float) -> JointPose {
        JointPose(
            translation: a.translation + (b.translation - a.translation) * w,
            rotation: simd_slerp(a.rotation, b.rotation, w),
            scale: a.scale + (b.scale - a.scale) * w
        )
    }
}

extension simd_float4x4 {
    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(t, 1)
        return m
    }

    static func scale(_ s: Float) -> simd_float4x4 {
        simd_float4x4(diagonal: SIMD4(s, s, s, 1))
    }

    static func rotation(_ q: simd_quatf) -> simd_float4x4 {
        simd_float4x4(q)
    }

    var position: SIMD3<Float> {
        SIMD3(columns.3.x, columns.3.y, columns.3.z)
    }
}

/// Global transforms and the skinning palette (`global * inverseBind`) for a pose.
/// Joints must be ordered parents first, which the converter guarantees.
func computeSkinning(
    pose: [JointPose], parents: [Int], inverseBind: [simd_float4x4],
    globals: inout [simd_float4x4], palette: inout [simd_float4x4]
) {
    let count = pose.count
    if globals.count != count { globals = Array(repeating: matrix_identity_float4x4, count: count) }
    if palette.count != count { palette = Array(repeating: matrix_identity_float4x4, count: count) }
    for j in 0..<count {
        let local = pose[j].matrix
        let parent = parents[j]
        globals[j] = parent >= 0 ? globals[parent] * local : local
        palette[j] = globals[j] * inverseBind[j]
    }
}
