import RealityKit

/// A model's whole animation timeline as joint poses at a fixed frame rate.
///
/// Clip strategy (see CLAUDE.md): each model has one timeline with all clips end to end.
/// We read its frames once, slice them by the clip index, blend them ourselves, and write
/// `jointTransforms` every frame. RealityKit's own animation player is not used, which is
/// what lets the procedural layer (tail, head, ears) sit cleanly on top of the clips.
struct PoseTrack {
    let frameRate: Double
    /// Timeline time of frame 0.
    let startTime: Double
    /// `frames[f][j]` is joint `j`'s local transform at frame `f`.
    let frames: [[Transform]]

    var jointCount: Int { frames.first?.count ?? 0 }

    /// Reads the frames of the model's sampled joint animation, if it has one.
    @MainActor
    init?(model: ModelEntity) {
        guard let sampled = model.availableAnimations
            .compactMap({ $0.definition as? SampledAnimation<JointTransforms> })
            .first,
            !sampled.frames.isEmpty, sampled.frameInterval > 0
        else { return nil }
        frameRate = 1 / Double(sampled.frameInterval)
        startTime = sampled.start
        frames = sampled.frames.map { Array($0) }
    }

    /// Writes the pose of `clip` at `time` seconds into it, blending between frames.
    func sample(_ clip: ModelIndex.Clip, at time: Double, loop: Bool, into pose: inout [Transform]) {
        let length = max(clip.duration, 0)
        var t = time
        if loop, length > 0 {
            t = t.truncatingRemainder(dividingBy: length)
            if t < 0 { t += length }
        } else {
            t = min(max(t, 0), length)
        }
        let position = max(0, (clip.start + t - startTime) * frameRate)
        let last = min(Int(((clip.end - startTime) * frameRate).rounded()), frames.count - 1)
        let i0 = min(Int(position), last)
        let i1 = min(i0 + 1, last)
        let w = Float(position - Double(i0))
        let a = frames[i0], b = frames[i1]
        if pose.count != a.count { pose = a }
        for j in 0..<a.count {
            pose[j] = Self.mix(a[j], b[j], w)
        }
    }

    static func mix(_ a: Transform, _ b: Transform, _ w: Float) -> Transform {
        Transform(
            scale: a.scale + (b.scale - a.scale) * w,
            rotation: simd_slerp(a.rotation, b.rotation, w),
            translation: a.translation + (b.translation - a.translation) * w
        )
    }
}
