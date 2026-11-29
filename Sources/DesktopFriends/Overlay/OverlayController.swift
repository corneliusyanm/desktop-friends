import AppKit
import Metal

/// Owns one strip per display and polls the mouse to switch click-through on and off.
/// No global event monitors: we only read `NSEvent.mouseLocation` on a timer.
@MainActor
final class OverlayController {
    /// Height of each strip in points.
    var stripHeight: CGFloat = 200

    private let device: MTLDevice
    private var strips: [CGDirectDisplayID: Strip] = [:]
    private var visible = true
    private var mouseTimer: Timer?
    private var mouseInterval: TimeInterval = 0
    private var screenObserver: NSObjectProtocol?

    init() {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal is not available") }
        self.device = device
    }

    func start() {
        rebuildStrips()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildStrips() }
        }
        pollMouse()
        loadPet()
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        for strip in strips.values { strip.setVisible(visible) }
    }

    /// Strip frame for a screen: full width, along the bottom of the visible area (above the Dock).
    static func stripFrame(for screen: NSScreen, height: CGFloat) -> NSRect {
        let area = screen.visibleFrame
        return NSRect(x: area.minX, y: area.minY, width: area.width, height: height)
    }

    private func rebuildStrips() {
        var seen = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            seen.insert(id)
            let frame = Self.stripFrame(for: screen, height: stripHeight)
            if let strip = strips[id] {
                strip.updateFrame(frame)
            } else {
                do {
                    let strip = try Strip(frame: frame, device: device)
                    strip.setVisible(visible)
                    strips[id] = strip
                } catch {
                    debugLog("could not create strip: \(error)")
                }
            }
        }
        for id in strips.keys where !seen.contains(id) {
            strips[id]?.close()
            strips[id] = nil
        }
    }

    private func loadPet() {
        guard let resources = DebugOptions.resources else { return }
        Task { @MainActor [weak self] in
            do {
                let pet = try await PetModel.load(id: DebugOptions.petID, resources: resources)
                guard let self, let id = NSScreen.screens.first?.displayID, let strip = self.strips[id] else { return }
                strip.attach(pet)
            } catch {
                debugLog("pet failed to load: \(error)")
            }
        }
    }

    private func pollMouse() {
        let mouse = NSEvent.mouseLocation
        var near = false
        for strip in strips.values {
            if strip.panel.frame.insetBy(dx: -40, dy: -80).contains(mouse) { near = true }
            strip.updateClickThrough(mouse: mouse)
        }
        // Poll fast only when the cursor is near a strip.
        schedulePolling(interval: near ? 1.0 / 30 : 0.25)
    }

    private func schedulePolling(interval: TimeInterval) {
        guard interval != mouseInterval || mouseTimer == nil else { return }
        mouseInterval = interval
        mouseTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollMouse() }
        }
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        mouseTimer = timer
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
