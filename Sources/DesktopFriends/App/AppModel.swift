import AppKit
import Observation

/// App-wide state shown in the menu bar.
@MainActor
@Observable
final class AppModel {
    private(set) var dogsVisible = true
    private(set) var walksOnScreenEdge: Bool
    @ObservationIgnored private let settings = SettingsStore()
    @ObservationIgnored private var overlay: OverlayController?

    init() {
        walksOnScreenEdge = settings.settings.ground == .screenEdge
    }

    func start() {
        let overlay = OverlayController(settings: settings)
        overlay.start()
        self.overlay = overlay
    }

    func toggleDogs() {
        dogsVisible.toggle()
        overlay?.setVisible(dogsVisible)
    }

    func setWalksOnScreenEdge(_ on: Bool) {
        settings.update { $0.ground = on ? .screenEdge : .dockTop }
        walksOnScreenEdge = on
        overlay?.groundChanged()
    }
}
