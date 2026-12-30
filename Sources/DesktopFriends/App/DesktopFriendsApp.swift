import AppKit
import SwiftUI

@main
struct DesktopFriendsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Desktop Friends", systemImage: "pawprint.fill") {
            MenuBarContent(model: appDelegate.model)
        }
        Window("Desktop Friends Settings", id: "settings") {
            SettingsView(model: appDelegate.model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

struct MenuBarContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = model.revision
        Button(model.dogsVisible ? "Hide All Dogs" : "Show All Dogs") { model.toggleDogs() }
        Menu("Dogs") {
            ForEach(model.allPets, id: \.id) { pet in
                Toggle(pet.name, isOn: Binding(get: { model.isShown(pet.id) }, set: { model.setShown(pet.id, $0) }))
            }
        }
        Picker("Dogs' Energy", selection: Binding(get: { model.dogsEnergy }, set: { model.setDogsEnergy($0) })) {
            Text("Active").tag(Liveliness.active)
            Text("Chill").tag(Liveliness.chill)
        }
        Menu("Dog Size") {
            ForEach(model.screenNames, id: \.self) { screen in
                Section("\(screen): \(Int((model.dogSize(onScreen: screen) * 100).rounded()))%") {
                    Button("Bigger") { model.setDogSize(model.dogSize(onScreen: screen) + 0.1, onScreen: screen) }
                    Button("Smaller") { model.setDogSize(model.dogSize(onScreen: screen) - 0.1, onScreen: screen) }
                }
            }
        }
        Toggle("Walk Between Screens", isOn: Binding(get: { model.walksBetweenScreens }, set: { model.setWalksBetweenScreens($0) }))
        Button("Give Treat") { model.giveTreat() }
        Button("Throw Ball") { model.throwBall() }
        Divider()
        Toggle("Watch for Distractions", isOn: Binding(
            get: { model.watcherConfig.enabled },
            set: { on in model.updateWatcher { $0.enabled = on } }))
        Text(model.watcherStatus)
        Text(model.todayText)
        if let until = model.snoozedUntil {
            Text("On a break until \(until.formatted(date: .omitted, time: .shortened))")
        } else {
            Button("Take a \(model.watcherConfig.snoozeMinutes) Minute Break (\(model.snoozesLeft) left today)") { model.takeBreak() }
                .disabled(model.snoozesLeft == 0)
        }
        Toggle("Quiet Mode (no sound)", isOn: Binding(
            get: { model.watcherConfig.manualQuiet },
            set: { on in model.updateWatcher { $0.manualQuiet = on } }))
        Toggle("Mute Sounds", isOn: Binding(get: { model.soundMuted }, set: { model.setSoundMuted($0) }))
        if let browser = model.permissionNeededFor {
            Text("Allow Automation for \(browser) in System Settings to watch tabs")
        }
        Divider()
        if let text = model.focusText {
            Text("Focusing: \(text) left")
            Button("Stop Focus Session") { model.cancelFocus() }
        } else {
            Button("Focus for 25 Minutes") { model.startFocus(minutes: 25) }
            Button("Focus for 50 Minutes") { model.startFocus(minutes: 50) }
        }
        Divider()
        Button("Settings and Stats…") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "settings")
        }
        Button("About Desktop Friends") { model.showAbout() }
        Button("Quit Desktop Friends") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    /// Closing the settings window must not quit a menu bar app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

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
