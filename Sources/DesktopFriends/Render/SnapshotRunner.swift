import AppKit
import ImageIO
import Metal
import UniformTypeIdentifiers

/// `DF_SNAPSHOT=<folder>` (debug builds only): renders a few poses off screen, saves PNGs,
/// prints checks, then quits. Verifies transparency, size, facing and joint control without
/// any screen capture permission.
@MainActor
enum SnapshotRunner {
    static func run(to folder: String) {
        do {
            try render(into: URL(fileURLWithPath: folder, isDirectory: true))
        } catch {
            print("snapshot failed: \(error)")
        }
        NSApp.terminate(nil)
    }

    private static func render(into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let device = MTLCreateSystemDefaultDevice(), let resources = DebugOptions.resources else { return }
        let points = CGSize(width: 600, height: 200)
        let scale: CGFloat = 2
        let renderer = try StripRenderer(device: device)
        renderer.resize(to: points)

        let pet = try Pet.load(id: DebugOptions.petID, resources: resources, device: device)
        renderer.pets = [pet]
        let data = pet.asset.data
        print("model: \(data.index.vertexCount) vertices, \(data.index.triangles) triangles, \(data.jointCount) joints "
              + "(\(data.skinningJoints.count) skin the mesh), \(data.frameCount) frames at \(data.index.fps) fps")
        print("tail joints \(pet.tailJoints), head \(pet.headJoint.map(String.init) ?? "none")")

        let shots: [(name: String, state: String, time: Double, wag: Float?, yaw: Float)] = [
            ("1-idle", "idle", 0, nil, 0),
            ("2-walk-a", "walk", 0.1, nil, 0),
            ("3-walk-b", "walk", 0.6, nil, 0),
            ("4-wag-a", "idle", 0, 0.8, 0),
            ("5-wag-b", "idle", 0, -0.8, 0),
            ("6-facing-you", "idle", 0, nil, -.pi / 2),
            ("7-facing-left", "walk", 0.35, nil, -.pi),
        ]
        for shot in shots {
            let player = PosePlayer(pet: pet)
            player.play(state: shot.state, fade: 0)
            player.advance(shot.time)
            player.wagOverride = shot.wag
            player.apply()
            pet.yaw = shot.yaw
            let snap = try renderer.snapshot(pixelWidth: Int(points.width * scale), pixelHeight: Int(points.height * scale))
            try writePNG(snap.image, to: folder.appending(path: "\(shot.name).png"))
            report(shot.name, snap, scale: scale, predicted: renderer.viewRect(of: pet))
        }
    }

    /// Prints where pixels were drawn (points, origin bottom-left) next to the hit rectangle.
    private static func report(_ name: String, _ snap: StripRenderer.Snapshot, scale: CGFloat, predicted: CGRect?) {
        var minX = snap.width, minY = snap.height, maxX = -1, maxY = -1
        for y in 0..<snap.height {
            let row = y * snap.width * 4
            // Count only clearly visible pixels, not the faint shadow.
            for x in 0..<snap.width where snap.bytes[row + x * 4 + 3] > 200 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let corner = snap.bytes[3]
        guard maxX >= 0 else {
            print("\(name): nothing drawn, corner alpha \(corner)")
            return
        }
        let drawn = CGRect(
            x: CGFloat(minX) / scale, y: CGFloat(snap.height - 1 - maxY) / scale,
            width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
        let covered = predicted.map { $0.contains(drawn) } ?? false
        print("\(name): drawn \(format(drawn)), hit rect \(predicted.map(format) ?? "none"), "
              + "hit rect covers it: \(covered), corner alpha \(corner)")
    }

    private static func format(_ r: CGRect) -> String {
        String(format: "x %.0f..%.0f y %.0f..%.0f (%.0f x %.0f pt)", r.minX, r.maxX, r.minY, r.maxY, r.width, r.height)
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
