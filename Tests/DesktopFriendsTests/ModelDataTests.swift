import Foundation
import simd
import Testing
@testable import DesktopFriends

/// Checks the converted model file and the pose math that drives skinning.
struct ModelDataTests {
    static let modelFolder = PetDefinitionTests.resources.appending(path: "Models/quaternius-shiba")

    @Test func modelFileLoadsAndMatchesItsIndex() throws {
        let model = try ModelData.load(from: Self.modelFolder)
        #expect(model.jointCount == model.index.parents.count)
        #expect(model.indices.count == model.index.indexCount)
        #expect(model.vertices.count == model.index.vertexCount * ModelData.vertexStride)
        #expect(model.frames.count == model.index.frameCount * model.jointCount * 10)
        #expect(model.indices.allSatisfy { Int($0) < model.index.vertexCount })
        #expect(!model.skinningJoints.isEmpty)
    }

    @Test func clipRangesAreOrderedAndInsideTheTimeline() throws {
        let index = try ModelIndex.load(from: Self.modelFolder.appending(path: "model.json"))
        var previousEnd = -1.0
        for clip in index.clips {
            #expect(clip.start > previousEnd, "\(clip.name) overlaps the clip before it")
            #expect(clip.end > clip.start, "\(clip.name) has no length")
            #expect(clip.end <= index.timelineDuration + 0.001, "\(clip.name) ends after the timeline")
            previousEnd = clip.end
        }
    }

    @Test func restPoseGivesIdentitySkinning() throws {
        // At the bind pose every skinning matrix must be identity, or the mesh would move.
        let model = try ModelData.load(from: Self.modelFolder)
        var globals: [simd_float4x4] = []
        var palette: [simd_float4x4] = []
        computeSkinning(pose: model.restPose, parents: model.index.parents, inverseBind: model.inverseBind,
                        globals: &globals, palette: &palette)
        for (j, m) in palette.enumerated() {
            let error = (0..<4).map { c in simd_length(m[c] - matrix_identity_float4x4[c]) }.max() ?? 0
            #expect(error < 1e-3, "joint \(model.index.joints[j]) skin matrix is off by \(error)")
        }
    }

    @Test func sampleLandsOnExactFramesAndLoops() throws {
        let model = try ModelData.load(from: Self.modelFolder)
        let track = PoseTrack(model: model)
        let walk = try #require(model.index.clip(named: "Walk"))
        var pose: [JointPose] = []

        track.sample(walk, at: 0, loop: true, into: &pose)
        let firstFrame = Int((walk.start * model.index.fps).rounded())
        #expect(pose == Array(model.frame(firstFrame)))

        // One full loop later we are back at the start.
        var looped: [JointPose] = []
        track.sample(walk, at: walk.duration, loop: true, into: &looped)
        for j in pose.indices {
            #expect(simd_length(pose[j].translation - looped[j].translation) < 1e-4)
        }

        // Without looping, time past the end holds the last frame.
        var held: [JointPose] = []
        track.sample(walk, at: walk.duration + 5, loop: false, into: &held)
        let lastFrame = Int((walk.end * model.index.fps).rounded())
        #expect(held == Array(model.frame(lastFrame)))
    }

    @Test func hitShapeCoversTheBodyWithSaneSizes() throws {
        let model = try ModelData.load(from: Self.modelFolder)
        let height = model.index.bounds.max[1] - model.index.bounds.min[1]
        #expect(model.hitCapsules.count >= 20)
        for capsule in model.hitCapsules {
            #expect(capsule.radius > 0)
            #expect(capsule.radius < height * 0.3, "\(model.index.joints[capsule.joint]) capsule is too fat")
        }
        // Head, torso, tail and a paw all have a capsule.
        for name in ["Head", "Torso2", "Tail3", "FF.L"] {
            let joint = try #require(model.index.joint(named: name))
            #expect(model.hitCapsules.contains { $0.joint == joint }, "no capsule for \(name)")
        }
    }

    @Test func mixHalfwayIsBetweenBothPoses() {
        let a = JointPose(translation: [0, 0, 0], rotation: simd_quatf(angle: 0, axis: [0, 1, 0]), scale: .one)
        let b = JointPose(translation: [2, 0, 0], rotation: simd_quatf(angle: .pi / 2, axis: [0, 1, 0]), scale: [3, 3, 3])
        let m = JointPose.mix(a, b, 0.5)
        #expect(m.translation == [1, 0, 0])
        #expect(m.scale == [2, 2, 2])
        #expect(abs(m.rotation.angle - .pi / 4) < 1e-5)
    }

    @Test func truncatedFileIsRejected() throws {
        let index = try ModelIndex.load(from: Self.modelFolder.appending(path: "model.json"))
        let data = try Data(contentsOf: Self.modelFolder.appending(path: "model.bin"))
        #expect(throws: ModelData.LoadError.self) {
            try ModelData(index: index, binary: data.prefix(data.count - 4))
        }
        #expect(throws: ModelData.LoadError.badMagic) {
            try ModelData(index: index, binary: Data("NOPE".utf8) + data.dropFirst(4))
        }
    }
}
