import AppKit
import SwiftUI

@main
struct DesktopFriendsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Desktop Friends", systemImage: "pawprint.fill") {
            MenuBarContent(model: appDelegate.model)
        }
    }
}

struct MenuBarContent: View {
    let model: AppModel

    var body: some View {
        Button(model.dogsVisible ? "Hide Dogs" : "Show Dogs") {
            model.toggleDogs()
        }
        Toggle("Walk on Screen Edge", isOn: Binding(
            get: { model.walksOnScreenEdge },
            set: { model.setWalksOnScreenEdge($0) }))
        Divider()
        Button("Quit Desktop Friends") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar app: no Dock icon, even when run as a bare binary.
        NSApp.setActivationPolicy(.accessory)
        DebugOptions.scheduleAutoQuit()
        if let path = DebugOptions.snapshotPath {
            SnapshotRunner.run(to: path)
            return
        }
        if DebugOptions.env["DF_BENCH"] == "1" {
            Benchmark.run()
            return
        }
        model.start()
    }
}
