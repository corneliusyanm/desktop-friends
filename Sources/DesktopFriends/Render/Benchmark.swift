import AppKit
import Darwin
import Metal

/// `DF_BENCH=1` (debug and measurement builds only): renders off screen in several setups and
/// prints CPU time per frame and memory, then quits. Shows what drives the per-frame cost
/// without putting anything on screen.
@MainActor
enum Benchmark {
    struct Setup {
        var name: String
        var width: Int
        var height: Int
        var pets = 1
        var pose = true
    }

    static func run() {
        do {
            try runAll()
        } catch {
            print("benchmark failed: \(error)")
        }
        NSApp.terminate(nil)
    }

    private static func runAll() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let resources = DebugOptions.resources else { return }
        let frames = Int(DebugOptions.env["DF_BENCH_FRAMES"] ?? "") ?? 300
        print("setup                         CPU ms/frame  wall ms/frame  footprint")
        print("(before any renderer)                                     \(footprintMB()) MB")
        let setups: [Setup] = [
            Setup(name: "laptop strip 3024x400", width: 3024, height: 400),
            Setup(name: "laptop strip, no pose", width: 3024, height: 400, pose: false),
            Setup(name: "laptop strip, 3 dogs", width: 3024, height: 400, pets: 3),
            Setup(name: "ultrawide strip 5120x200", width: 5120, height: 200, pets: 3),
            Setup(name: "dog tile 520x400", width: 520, height: 400),
            Setup(name: "tiny 260x200", width: 260, height: 200),
        ]
        if let only = Int(DebugOptions.env["DF_BENCH_ONLY"] ?? ""), setups.indices.contains(only) {
            try measure(setups[only], frames: frames, device: device, resources: resources)
            return
        }
        for setup in setups {
            try measure(setup, frames: frames, device: device, resources: resources)
        }
    }

    private static func measure(_ setup: Setup, frames: Int, device: MTLDevice, resources: URL) throws {
        let single = DebugOptions.env["DF_BENCH_ONLY"] != nil
        let renderer = try StripRenderer(device: device)
        if single { print("  after renderer setup (shaders, pipelines): \(footprintMB()) MB") }
        defer { if single { print("  done") } }
        renderer.resize(to: CGSize(width: setup.width / 2, height: setup.height / 2))
        var players: [PosePlayer] = []
        for i in 0..<setup.pets {
            let pet = try Pet.load(id: DebugOptions.petID, resources: resources, device: device)
            pet.position.x = Float(i - 1) * 0.6
            renderer.pets.append(pet)
            let player = PosePlayer(pet: pet)
            player.play(state: "walk", fade: 0)
            players.append(player)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: StripRenderer.colorFormat, width: setup.width, height: setup.height, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { return }

        func frame() {
            if setup.pose {
                for player in players {
                    player.advance(1.0 / 30)
                    player.apply()
                }
            }
            renderer.renderOffscreen(into: texture, wait: true)
        }

        if single { print("  after loading \(setup.pets) pet(s): \(footprintMB()) MB") }
        frame()
        if single { print("  after the first frame: \(footprintMB()) MB") }
        for _ in 0..<30 { frame() }  // warm up
        let cpuStart = processCPUSeconds()
        let wallStart = CACurrentMediaTime()
        for _ in 0..<frames { frame() }
        let cpu = (processCPUSeconds() - cpuStart) / Double(frames) * 1000
        let wall = (CACurrentMediaTime() - wallStart) / Double(frames) * 1000
        print(setup.name.padding(toLength: 30, withPad: " ", startingAt: 0)
              + String(format: "%8.3f      %8.3f      %5d MB", cpu, wall, footprintMB()))
    }

    /// User plus system CPU time of the whole process (all threads), in seconds.
    private static func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// Physical footprint, the number Activity Monitor shows as Memory.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }
}
