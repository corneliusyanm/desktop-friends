import AppKit

/// Developer switches read from environment variables. Normal use needs none of them.
///
/// - `DF_DEBUG=1`: print diagnostics to stderr.
/// - `DF_AUTOQUIT_SECONDS=30`: quit after 30 seconds (used for measurements).
/// - `DF_SPIKE_MODE=walk|idle|rest|cycle`: force one behavior in the M0 spike.
/// - `DF_WALK_FPS=30`, `DF_IDLE_FPS=15`: frame rates while walking and while idle.
/// - `DF_PET=shiba`: which `Resources/Pets/<id>/pet.json` to load.
/// - `DF_RESOURCES=/some/folder`: load `Pets/` and `Models/` from there instead of the bundle.
/// - `DF_SNAPSHOT=/some/folder`: render a few poses off screen, save PNGs there, print checks, quit.
/// - `DF_BENCH=1`: off-screen render benchmark (CPU per frame, memory), then quit.
///   `DF_BENCH_ONLY=<index>` runs one setup; `DF_BENCH_FRAMES=300` sets the frame count.
/// - `DF_PITCH_DEGREES=12`: camera tilt.
///
/// Only debug and measurement builds read these. Release builds have no environment reads
/// and no snapshot file writes, so the app touches nothing outside its own folders.
enum DebugOptions {
    #if DEBUG || DF_DEV_SWITCHES
    static let env = ProcessInfo.processInfo.environment
    #else
    static let env: [String: String] = [:]
    #endif

    static let verbose = env["DF_DEBUG"] == "1"
    static let spikeMode = env["DF_SPIKE_MODE"] ?? "cycle"
    static let walkFPS = Int(env["DF_WALK_FPS"] ?? "") ?? 30
    static let idleFPS = Int(env["DF_IDLE_FPS"] ?? "") ?? 15
    static let petID = env["DF_PET"] ?? "shiba"
    static let snapshotPath = env["DF_SNAPSHOT"]
    static let pitchDegrees = Float(env["DF_PITCH_DEGREES"] ?? "") ?? 12
    static let resourcesOverride = env["DF_RESOURCES"].map { URL(fileURLWithPath: $0, isDirectory: true) }

    /// Folder holding `Pets/` and `Models/`.
    static var resources: URL? { resourcesOverride ?? Bundle.main.resourceURL }

    @MainActor
    static func scheduleAutoQuit() {
        guard let value = env["DF_AUTOQUIT_SECONDS"], let seconds = Double(value) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            NSApp.terminate(nil)
        }
    }
}

/// Prints to stderr when `DF_DEBUG=1`.
func debugLog(_ message: @autoclosure () -> String) {
    guard DebugOptions.verbose else { return }
    FileHandle.standardError.write(Data((message() + "\n").utf8))
}
