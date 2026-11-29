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

        if DebugOptions.env["DF_SNAPSHOT_SHEET"] == "1" {
            try renderClipSheet(into: folder, device: device, resources: resources)
            return
        }
        if let states = DebugOptions.env["DF_SNAPSHOT_STATES"] {
            try renderStateSheet(states.split(separator: ",").map(String.init), into: folder, device: device, resources: resources)
            return
        }

        let pet = try Pet.load(id: DebugOptions.petID, resources: resources, device: device)
        renderer.pets = [pet]
        let data = pet.asset.data
        print("model: \(data.index.vertexCount) vertices, \(data.index.triangles) triangles, \(data.jointCount) joints "
              + "(\(data.skinningJoints.count) skin the mesh), \(data.frameCount) frames at \(data.index.fps) fps")
        print("tail joints \(pet.rig.tail), head \(pet.rig.head.map(String.init) ?? "none"), feet \(pet.rig.feet.map(\.paw))")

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

    /// `DF_SNAPSHOT_STATES=idle,sit,lie`: those states side by side after they settle
    /// (states.png from the side, states-3q.png turned a little toward the viewer).
    /// A state name followed by "+look" also turns the head toward the viewer.
    private static func renderStateSheet(_ states: [String], into folder: URL, device: MTLDevice, resources: URL) throws {
        let first = try Pet.load(id: DebugOptions.petID, resources: resources, device: device)
        let spacing: Float = 0.75
        let renderer = try StripRenderer(device: device)
        let width = CGFloat(Float(states.count) * spacing * renderer.pointsPerMeter) + 40
        renderer.resize(to: CGSize(width: width, height: 200))
        var pets: [Pet] = []
        var players: [PosePlayer] = []
        for (i, entry) in states.enumerated() {
            let pet = i == 0 ? first : Pet(definition: first.definition, asset: first.asset)
            pet.position.x = (Float(i) - Float(states.count - 1) / 2) * spacing
            let player = PosePlayer(pet: pet)
            let parts = entry.split(separator: "+")
            if !player.play(state: String(parts[0]), fade: 0) { print("no state \(parts[0])") }
            if parts.contains("look") { player.lookTarget = SIMD3(pet.position.x, 0.45, 3) }
            pets.append(pet)
            players.append(player)
        }
        renderer.pets = pets
        print("ground speeds: walk \(first.groundSpeed(for: "walk")) m/s, run \(first.groundSpeed(for: "run")) m/s")
        for (name, yaw) in [("states", Float(0)), ("states-3q", Float(-0.6))] {
            for (pet, player) in zip(pets, players) {
                pet.yaw = yaw
                for _ in 0..<90 { player.advance(1.0 / 30) }
                player.apply()
            }
            let snap = try renderer.snapshot(pixelWidth: Int(width), pixelHeight: 200)
            try writePNG(snap.image, to: folder.appending(path: "\(name).png"))
        }
    }

    /// `DF_SNAPSHOT_SHEET=1`: every clip side by side, at its start, middle and end
    /// (sheet-0.png, sheet-50.png, sheet-100.png), to pick frames for poses.
    private static func renderClipSheet(into folder: URL, device: MTLDevice, resources: URL) throws {
        let first = try Pet.load(id: DebugOptions.petID, resources: resources, device: device)
        let clips = first.asset.data.index.clips
        let spacing: Float = 0.7
        let renderer = try StripRenderer(device: device)
        let width = CGFloat(Float(clips.count) * spacing * renderer.pointsPerMeter) + 40
        renderer.resize(to: CGSize(width: width, height: 200))
        var pets: [Pet] = [first]
        for _ in 1..<clips.count {
            pets.append(Pet(definition: first.definition, asset: first.asset))
        }
        for (i, pet) in pets.enumerated() {
            pet.position.x = (Float(i) - Float(clips.count - 1) / 2) * spacing
        }
        renderer.pets = pets
        print("sheet order: " + clips.map(\.name).joined(separator: ", "))
        for fraction in [0.0, 0.5, 1.0] {
            for (pet, clip) in zip(pets, clips) {
                var pose: [JointPose] = []
                pet.track.sample(clip, at: clip.duration * fraction, loop: false, into: &pose)
                pet.setPose(pose)
            }
            let snap = try renderer.snapshot(pixelWidth: Int(width), pixelHeight: 200)
            try writePNG(snap.image, to: folder.appending(path: "sheet-\(Int(fraction * 100)).png"))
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
