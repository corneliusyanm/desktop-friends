import simd

/// Samples clips from a model's single animation timeline.
///
/// Clip strategy (see CLAUDE.md): each model has one timeline with all clips end to end and a
/// clip index of time ranges. We sample and blend poses ourselves, add the procedural layer,
/// and skin on the GPU. Nothing plays animations for us.
struct PoseTrack {
    let model: ModelData

    var frameRate: Double { model.index.fps }

    /// Writes the pose of `clip` at `time` seconds into it, blending between frames.
    func sample(_ clip: ModelIndex.Clip, at time: Double, loop: Bool, into pose: inout [JointPose]) {
        let joints = model.jointCount
        if pose.count != joints { pose = model.restPose }
        let length = max(clip.duration, 0)
        var t = time
        if loop, length > 0 {
            t = t.truncatingRemainder(dividingBy: length)
            if t < 0 { t += length }
        } else {
            t = min(max(t, 0), length)
        }
        // Work in whole frames so rounding in the stored times never picks a neighbor clip.
        let first = Int((clip.start * frameRate).rounded())
        let last = min(first + max(clip.frames, 1) - 1, model.frameCount - 1)
        let position = min(Double(first) + t * frameRate, Double(last))
        let i0 = Int(position)
        let i1 = min(i0 + 1, last)
        let w = Float(position - Double(i0))
        let a = model.frame(i0), b = model.frame(i1)
        for j in 0..<joints {
            pose[j] = w == 0 ? a[a.startIndex + j] : JointPose.mix(a[a.startIndex + j], b[b.startIndex + j], w)
        }
    }
}
