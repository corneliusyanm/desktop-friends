import AppKit
import ImageIO
import Metal
import UniformTypeIdentifiers
import simd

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
        if let seconds = DebugOptions.env["DF_SCENE"].flatMap(Double.init) {
            try renderScene(seconds: seconds, into: folder, device: device, resources: resources)
            return
        }
        if let script = DebugOptions.env["DF_MOVIE"] {
            try renderMovie(script, into: folder, device: device, resources: resources)
            return
        }
        if let ids = DebugOptions.env["DF_SNAPSHOT_PETS"] {
            // Several pets side by side (pets.png side on, pets-3q.png turned to the viewer).
            let renderer = try StripRenderer(device: device)
            let list = ids.split(separator: ",").map(String.init)
            let spacing = Float(DebugOptions.env["DF_SNAPSHOT_SPACING"] ?? "") ?? 0.8
            let width = CGFloat(Float(list.count) * max(spacing, 0.8) * renderer.pointsPerMeter) + 40
            renderer.resize(to: CGSize(width: width, height: 200))
            var players: [PosePlayer] = []
            for (i, id) in list.enumerated() {
                let pet = try Pet.load(id: id, resources: resources, device: device)
                pet.position.x = (Float(i) - Float(list.count - 1) / 2) * spacing
                let player = PosePlayer(pet: pet)
                player.play(state: DebugOptions.env["DF_SNAPSHOT_STATE"] ?? "idle", fade: 0)
                renderer.pets.append(pet)
                players.append(player)
            }
            for (name, yaw) in [("pets", Float(0)), ("pets-3q", Float(-0.7))] {
                for (pet, player) in zip(renderer.pets, players) {
                    pet.yaw = yaw
                    for _ in 0..<60 { player.advance(1.0 / 30) }
                    player.apply()
                }
                let snap = try renderer.snapshot(pixelWidth: Int(width), pixelHeight: 200)
                try writePNG(snap.image, to: folder.appending(path: "\(name).png"))
            }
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
        if DebugOptions.verbose {
            let toPoints = pet.definition.scale * renderer.pointsPerMeter
            for c in data.hitCapsules.sorted(by: { $0.radius > $1.radius }) {
                print(String(format: "capsule %@: length %.1f pt, radius %.1f pt", data.index.joints[c.joint],
                             simd_distance(c.start, c.end) * toPoints, c.radius * toPoints))
            }
        }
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
            report(shot.name, snap, scale: scale, renderer: renderer, pet: pet)
        }
    }

    /// `DF_SCENE=60`: all dogs living on one laptop-wide strip for 60 seconds, with their real
    /// behavior. `DF_SCENE_SKIP=300` starts later, `DF_SCENE_EVERY=6` saves every 6th frame (time
    /// lapse), `DF_SCENE_ENERGY=chill`, `DF_SCENE_SEED=1`. Prints what each dog does.
    private static func renderScene(seconds: Double, into folder: URL, device: MTLDevice, resources: URL) throws {
        let env = DebugOptions.env
        let level = env["DF_SCENE_ENERGY"].flatMap(Liveliness.init(rawValue:)) ?? .active
        let seed = env["DF_SCENE_SEED"].flatMap(UInt64.init) ?? 1
        let skip = Int((env["DF_SCENE_SKIP"].flatMap(Double.init) ?? 0) * 30), every = env["DF_SCENE_EVERY"].flatMap(Int.init) ?? 1
        let renderer = try StripRenderer(device: device)
        renderer.groundOffset = 12
        renderer.resize(to: CGSize(width: 1512, height: 212))
        let half = renderer.halfWidthMeters - OverlayController.edgeMargin
        let dogs = try ["shiba", "golden", "corgi"].enumerated().map { i, id in
            DogController(pet: try Pet.load(id: id, resources: resources, device: device), x: Float(i - 1) * 2,
                          seed: seed &* 100 &+ UInt64(i), liveliness: level)
        }
        renderer.pets = dogs.map(\.pet)
        var saved = 0, shown = ["", "", ""]
        for frame in 0..<(skip + Int(seconds * 30)) {
            for (i, dog) in dogs.enumerated() {
                let others = dogs.filter { $0 !== dog }
                var context = DogContext(walkable: -half...half, hour: 14)
                context.others = others.map(\.behavior.x)
                context.moving = others.filter { $0.state == .wander || $0.state == .run }.count
                context.resting = others.filter { $0.state == .lie || $0.state == .sleep }.map(\.behavior.x)
                dog.update(dt: 1.0 / 30, context: context)
                renderer.keepInView(dog.pet, dt: 1.0 / 30)
                let look = dog.behavior.look.animation
                if frame >= skip, look != shown[i] {
                    shown[i] = look
                    print(String(format: "%6.1f %@ %@", Double(frame - skip) / 30, dog.pet.definition.id, look))
                }
            }
            if frame >= skip, (frame - skip) % every == 0 {
                let snap = try renderer.snapshot(pixelWidth: 1512, pixelHeight: 212)
                try writePNG(snap.image, to: folder.appending(path: String(format: "f%05d.png", saved)))
                saved += 1
            }
        }
        print("scene: \(saved) frames")
    }

    /// `DF_MOVIE=idle@-0.5:4,walk:3,sit@-0.55:6`: plays states one after another (with the turn
    /// toward the viewer in radians and the seconds) exactly as the app would, and saves every
    /// frame at 30 fps. `DF_MOVIE_ZOOM=2` draws it larger, `DF_MOVIE_SIZE=600x300` sets the points.
    private static func renderMovie(_ script: String, into folder: URL, device: MTLDevice, resources: URL) throws {
        let pet = try Pet.load(id: DebugOptions.petID, resources: resources, device: device)
        let renderer = try StripRenderer(device: device)
        let zoom = Float(DebugOptions.env["DF_MOVIE_ZOOM"] ?? "") ?? 1
        let size = (DebugOptions.env["DF_MOVIE_SIZE"] ?? "600x200").split(separator: "x").compactMap { Double($0) }
        renderer.pointsPerMeter = 230 * zoom
        renderer.groundOffset = 12 * zoom + (Float(DebugOptions.env["DF_MOVIE_LOWER"] ?? "") ?? 0)
        renderer.resize(to: CGSize(width: size[0], height: size[1]))
        renderer.pets = [pet]
        let player = PosePlayer(pet: pet)
        let segments = script.split(separator: ",").map { part -> (state: String, yaw: Float, seconds: Double) in
            let pieces = part.split(separator: ":"), name = pieces[0].split(separator: "@")
            return (String(name[0]), name.count > 1 ? Float(name[1]) ?? 0 : 0, Double(pieces[1]) ?? 1)
        }
        // `DF_MOVIE_PANT=0.6`: pants that share of the time, as the app would.
        let panting = DebugOptions.env["DF_MOVIE_PANT"].flatMap(Double.init) ?? 0
        let range = pet.definition.personality.pantSeconds
        var pant = PantRhythm(seed: DebugOptions.env["DF_SCENE_SEED"].flatMap(UInt64.init) ?? 3, seconds: range[0]...range[1])
        pet.position.x = Float(DebugOptions.env["DF_MOVIE_X"] ?? "") ?? 0
        pet.yaw = segments.first?.yaw ?? 0
        // `DF_MOVIE_LOOK=0.5,1.5,1`: looks at that point (meters), like at a cursor.
        let look = (DebugOptions.env["DF_MOVIE_LOOK"] ?? "").split(separator: ",").compactMap { Float($0) }
        if look.count == 3 { player.lookTarget = SIMD3(look[0], look[1], look[2]) }
        // Stickers: `DF_MOVIE_PLAIN=1` leaves out the shadow and the app's own tail wag, and writes where
        // some joints are in every frame (points.txt: frame, joint, x, y in pixels from the top left).
        let plain = DebugOptions.env["DF_MOVIE_PLAIN"] == "1"
        renderer.drawsShadows = !plain
        var points = ""
        var frame = 0
        for segment in segments {
            if !player.play(state: segment.state, fade: frame == 0 ? 0 : 0.3) { print("no state \(segment.state)") }
            player.wagAmplitude = segment.state == "walk" ? 0.12 : 0.3
            player.wagFrequency = segment.state == "walk" ? 1.6 : 2.6
            for _ in 0..<Int(segment.seconds * 30) {
                pet.yaw += (segment.yaw - pet.yaw) * 0.18
                if ["walk", "run"].contains(segment.state) { pet.position.x += pet.groundSpeed(for: segment.state) / 30 }
                pant.update(dt: 1.0 / 30, share: panting, effort: 0, headRoll: pet.headRoll)
                player.mouth = pant.pose
                if plain { player.wagAmplitude = 0 }
                if !(plain && frame == 0) { player.advance(1.0 / 30) }
                player.apply()
                if plain {
                    for name in ["Head", "LidTop.L", "LidTop.R", "Jaw", "Tongue2", "Tail"] {
                        guard let j = pet.asset.data.index.joint(named: name) else { continue }
                        let w = pet.modelMatrix * SIMD4(pet.globals[j].position, 1)
                        let p = renderer.viewPoint(forWorld: SIMD3(w.x, w.y, w.z))
                        points += "\(frame) \(name) \(p.x * 2) \((size[1] - p.y) * 2)\n"
                    }
                }
                if renderer.groundOffset >= 0, !plain { renderer.keepInView(pet, dt: 1.0 / 30) }
                let snap = try renderer.snapshot(pixelWidth: Int(size[0] * 2), pixelHeight: Int(size[1] * 2))
                try writePNG(snap.image, to: folder.appending(path: String(format: "f%05d.png", frame)))
                frame += 1
            }
        }
        if plain { try points.write(to: folder.appending(path: "points.txt"), atomically: true, encoding: .utf8) }
        print("movie: \(frame) frames, walk \(pet.groundSpeed(for: "walk")) m/s")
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
            if parts[0] == "dragged" { pet.position.y = 0.12; player.sway = 1 }
            pets.append(pet)
            players.append(player)
        }
        renderer.pets = pets
        print("ground speeds: walk \(first.groundSpeed(for: "walk")) m/s, run \(first.groundSpeed(for: "run")) m/s")
        for (name, yaw) in [("states", Float(0)), ("states-3q", Float(-0.6))] {
            for (i, (pet, player)) in zip(pets, players).enumerated() {
                pet.yaw = yaw
                let lift = pet.position.y
                for _ in 0..<90 { player.advance(1.0 / 30) }
                player.apply()
                pet.position.y = lift
                if states[i].contains("hearts") {
                    for _ in 0..<5 { renderer.spawnHeart(near: pet.headWorldPosition + SIMD3(0, 0.05, 0)) }
                }
            }
            renderer.updateHearts(dt: 0.45)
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

    /// Compares the hit shape with the drawn pixels: how much of the dog is clickable, and how
    /// much clickable area is empty (sampled every 2 px inside the dog's drawn box).
    private static func report(_ name: String, _ snap: StripRenderer.Snapshot, scale: CGFloat,
                               renderer: StripRenderer, pet: Pet) {
        var minX = snap.width, minY = snap.height, maxX = -1, maxY = -1
        for y in 0..<snap.height {
            let row = y * snap.width * 4
            for x in 0..<snap.width where snap.bytes[row + x * 4 + 3] > 200 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else {
            print("\(name): nothing drawn, corner alpha \(snap.bytes[3])")
            return
        }
        var dog = 0, dogHit = 0, empty = 0, emptyHit = 0
        for y in Swift.stride(from: max(minY - 20, 0), through: min(maxY + 20, snap.height - 1), by: 2) {
            for x in Swift.stride(from: max(minX - 20, 0), through: min(maxX + 20, snap.width - 1), by: 2) {
                let alpha = snap.bytes[(y * snap.width + x) * 4 + 3]
                let point = CGPoint(x: CGFloat(x) / scale, y: CGFloat(snap.height - 1 - y) / scale)
                let hit = renderer.hitTest(pet, at: point)
                if alpha > 200 {
                    dog += 1
                    if hit { dogHit += 1 }
                } else if alpha < 10 {
                    empty += 1
                    if hit { emptyHit += 1 }
                }
            }
        }
        let size = CGSize(width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
        print(String(format: "%@: %.0f x %.0f pt, clickable %.1f%% of the dog, %.1f%% of nearby empty space clickable, corner alpha %d",
                     name, size.width, size.height, Double(dogHit) * 100 / Double(max(dog, 1)),
                     Double(emptyHit) * 100 / Double(max(empty, 1)), snap.bytes[3]))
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
