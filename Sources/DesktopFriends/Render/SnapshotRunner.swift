import AppKit
import ImageIO
import Metal
import RealityKit
import UniformTypeIdentifiers

/// `DF_SNAPSHOT=<folder>` (debug builds only): renders a few poses off screen, saves PNGs,
/// prints checks, then quits. Verifies transparency, size, facing and joint control without
/// any screen capture permission.
@MainActor
enum SnapshotRunner {
    static func run(to folder: String) {
        Task { @MainActor in
            do {
                try await render(into: URL(fileURLWithPath: folder, isDirectory: true))
            } catch {
                print("snapshot failed: \(error)")
            }
            NSApp.terminate(nil)
        }
    }

    private static func render(into folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let device = MTLCreateSystemDefaultDevice(), let resources = DebugOptions.resources else { return }
        let points = CGSize(width: 600, height: 200)
        let scale: CGFloat = 2
        let renderer = try StripRenderer(device: device)
        renderer.resize(to: points)

        let pet = try await PetModel.load(id: DebugOptions.petID, resources: resources)
        renderer.scene.addChild(pet.root)
        let b = pet.root.visualBounds(relativeTo: nil)
        print(String(format: "pet bounds (m): x %.3f..%.3f  y %.3f..%.3f  z %.3f..%.3f",
                     b.min.x, b.max.x, b.min.y, b.max.y, b.min.z, b.max.z))
        print("joints \(pet.skinned.jointNames.count), frames \(pet.track.frames.count) at \(pet.track.frameRate) fps, "
              + "tail joints \(pet.tailJoints), head \(pet.headJoint.map(String.init) ?? "none")")

        if DebugOptions.snapshotCube {
            pet.root.isEnabled = false
            let cube = ModelEntity(mesh: .generateBox(size: 0.5),
                                   materials: [SimpleMaterial(color: .systemBlue, isMetallic: false)])
            cube.position = [0, 0.25, 0]
            renderer.scene.addChild(cube)
            let snap = try await renderer.snapshot(pixelWidth: Int(points.width * scale), pixelHeight: Int(points.height * scale))
            try writePNG(snap.image, to: folder.appending(path: "0-cube.png"))
            report("0-cube (0.5 m)", snap, scale: scale, predicted: renderer.viewRect(of: cube))
            return
        }

        let shots: [(name: String, state: String, time: Double, wag: Float?)] = [
            ("1-idle", "idle", 0, nil),
            ("2-walk-a", "walk", 0.1, nil),
            ("3-walk-b", "walk", 0.6, nil),
            ("4-wag-a", "idle", 0, 0.8),
            ("5-wag-b", "idle", 0, -0.8),
        ]
        for shot in shots {
            let player = PosePlayer(pet: pet)
            player.play(state: shot.state, fade: 0)
            player.advance(shot.time)
            player.wagOverride = shot.wag
            player.apply()
            let snap = try await renderer.snapshot(pixelWidth: Int(points.width * scale), pixelHeight: Int(points.height * scale))
            try writePNG(snap.image, to: folder.appending(path: "\(shot.name).png"))
            report(shot.name, snap, scale: scale, predicted: renderer.viewRect(of: pet.root))
        }
    }

    /// Prints where pixels were drawn (points, origin bottom-left) next to the predicted rectangle.
    private static func report(_ name: String, _ snap: StripRenderer.Snapshot, scale: CGFloat, predicted: CGRect?) {
        var minX = snap.width, minY = snap.height, maxX = -1, maxY = -1
        for y in 0..<snap.height {
            let row = y * snap.width * 4
            for x in 0..<snap.width where snap.bytes[row + x * 4 + 3] > 8 {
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
        print("\(name): drawn \(format(drawn)), predicted \(predicted.map(format) ?? "none"), corner alpha \(corner)")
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
