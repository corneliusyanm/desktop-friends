import AppKit
import Observation

/// App-wide state shown in the menu bar.
@MainActor
@Observable
final class AppModel {
    private(set) var dogsVisible = true
    @ObservationIgnored private var overlay: OverlayController?

    func start() {
        let overlay = OverlayController()
        overlay.start()
        self.overlay = overlay
    }

    func toggleDogs() {
        dogsVisible.toggle()
        overlay?.setVisible(dogsVisible)
    }
}
