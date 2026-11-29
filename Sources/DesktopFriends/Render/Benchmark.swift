import AppKit
import Darwin
import Metal
import RealityKit

/// `DF_BENCH=1` (debug and measurement builds only): renders off screen in several setups and
/// prints CPU time per frame and memory, then quits. Finds what drives the per-frame cost
/// without putting anything on screen.
@MainActor
enum Benchmark {
    struct Setup {
        var name: String
        var width: Int
        var height: Int
        var msaa: Bool = true
        var toneMapping: Bool = true
        var imageLight: Bool = true
        var pet: Bool = true
        var pose: Bool = true
    }

    static func run() {
        Task { @MainActor in
            do {
                try await runAll()
            } catch {
                print("benchmark failed: \(error)")
            }
            NSApp.terminate(nil)
        }
    }

    private static func runAll() async throws {
        guard let device = MTLCreateSystemDefaultDevice(), let resources = DebugOptions.resources else { return }
        let frames = Int(DebugOptions.env["DF_BENCH_FRAMES"] ?? "") ?? 150
        print("setup                         CPU ms/frame  wall ms/frame  footprint")
        print("(before any renderer)                                     \(footprintMB()) MB")
        let setups: [Setup] = [
            Setup(name: "strip 3024x400 (current)", width: 3024, height: 400),
            Setup(name: "strip, no pose updates", width: 3024, height: 400, pose: false),
            Setup(name: "strip, no MSAA", width: 3024, height: 400, msaa: false),
            Setup(name: "strip, no tone mapping", width: 3024, height: 400, toneMapping: false),
            Setup(name: "strip, no image light", width: 3024, height: 400, imageLight: false),
            Setup(name: "strip, all three off", width: 3024, height: 400, msaa: false, toneMapping: false, imageLight: false),
            Setup(name: "strip, empty scene", width: 3024, height: 400, pet: false),
            Setup(name: "dog tile 520x400", width: 520, height: 400),
            Setup(name: "dog tile 260x200 (1x)", width: 260, height: 200),
            Setup(name: "ultrawide strip 5120x200", width: 5120, height: 200),
        ]
        // DF_BENCH_ONLY=<index> runs one setup, so memory is not mixed with earlier setups.
        if let only = Int(DebugOptions.env["DF_BENCH_ONLY"] ?? ""), setups.indices.contains(only) {
            try await measure(setups[only], frames: frames, device: device, resources: resources)
            return
        }
        for setup in setups {
            try await measure(setup, frames: frames, device: device, resources: resources)
        }
    }

    private static func measure(_ setup: Setup, frames: Int, device: MTLDevice, resources: URL) async throws {
        let renderer = try StripRenderer(device: device)
        if DebugOptions.env["DF_BENCH_ONLY"] != nil {
            print("  after RealityRenderer init: \(footprintMB()) MB")
        }
        renderer.resize(to: CGSize(width: setup.width / 2, height: setup.height / 2))
        renderer.renderer.cameraSettings.antialiasing = setup.msaa ? .multisample4X : .none
        renderer.renderer.cameraSettings.isToneMappingEnabled = setup.toneMapping
        if !setup.imageLight { renderer.renderer.lighting.resource = nil }

        var player: PosePlayer?
        if setup.pet {
            let pet = try await PetModel.load(id: DebugOptions.petID, resources: resources)
            renderer.scene.addChild(pet.root)
            let p = PosePlayer(pet: pet)
            p.play(state: "walk", fade: 0)
            player = p
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: setup.width, height: setup.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { return }
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))

        func frame() async throws {
            if setup.pose {
                player?.advance(1.0 / 30)
                player?.apply()
            }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                do {
                    try renderer.renderer.updateAndRender(deltaTime: 1.0 / 30, cameraOutput: output, onComplete: { _ in
                        continuation.resume()
                    })
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        if DebugOptions.env["DF_BENCH_ONLY"] != nil {
            print("  after loading the pet: \(footprintMB()) MB")
        }
        try await frame()
        if DebugOptions.env["DF_BENCH_ONLY"] != nil {
            print("  after the first frame: \(footprintMB()) MB")
        }
        for _ in 0..<30 { try await frame() }  // warm up
        let cpuStart = processCPUSeconds()
        let wallStart = CACurrentMediaTime()
        for _ in 0..<frames { try await frame() }
        let cpu = (processCPUSeconds() - cpuStart) / Double(frames) * 1000
        let wall = (CACurrentMediaTime() - wallStart) / Double(frames) * 1000
        print(setup.name.padding(toLength: 30, withPad: " ", startingAt: 0)
              + String(format: "%8.2f      %8.2f      %5d MB", cpu, wall, footprintMB()))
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
