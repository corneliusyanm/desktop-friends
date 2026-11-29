import AppKit
import Metal

/// Owns one strip per display, the dogs, and the mouse polling that switches click-through
/// on and off. No global event monitors: we only read `NSEvent.mouseLocation` on a timer.
@MainActor
final class OverlayController {
    /// Height of the area dogs live in, above the ground line, in points.
    nonisolated static let stripHeight: CGFloat = 200
    /// The strip reaches this far below the ground line (into the Dock) so paws are not cut
    /// off when a dog turns to face you.
    nonisolated static let groundMargin: CGFloat = 12
    /// Dogs keep this far (meters) from strip ends that do not lead to another display.
    nonisolated static let edgeMargin: Float = 0.45

    struct Geometry: Equatable {
        var frame: NSRect
        /// Points from the frame's bottom to the ground line.
        var groundOffset: CGFloat
    }

    private let device: MTLDevice
    private let settings: SettingsStore
    private var strips: [CGDirectDisplayID: Strip] = [:]
    private var visible = true
    private var mouseTimer: Timer?
    private var mouseInterval: TimeInterval = 0
    private var screenObserver: NSObjectProtocol?

    init(settings: SettingsStore) {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal is not available") }
        self.device = device
        self.settings = settings
    }

    func start() {
        rebuildStrips()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildStrips() }
        }
        pollMouse()
        addDogs()
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        for strip in strips.values { strip.setVisible(visible) }
    }

    /// The ground setting changed: move the strips.
    func groundChanged() {
        rebuildStrips()
    }

    // MARK: Geometry (pure, unit tested)

    /// Where a screen's strip goes. On top of the Dock: the bottom of the visible area (which
    /// also leaves out a Dock on the left or right). Screen edge: the bottom of the screen.
    nonisolated static func geometry(screenFrame: NSRect, visibleFrame: NSRect, ground: AppSettings.Ground) -> Geometry {
        let area = ground == .dockTop ? visibleFrame : screenFrame
        let groundY = area.minY
        let bottom = max(screenFrame.minY, groundY - groundMargin)
        let offset = groundY - bottom
        return Geometry(
            frame: NSRect(x: area.minX, y: bottom, width: area.width, height: stripHeight + offset),
            groundOffset: offset)
    }

    /// Index of the screen that continues `frame` to the right (or left): touching edges and
    /// overlapping heights.
    nonisolated static func neighbor(of frame: NSRect, among frames: [NSRect], towardRight: Bool) -> Int? {
        frames.firstIndex { other in
            guard other != frame else { return false }
            let touching = towardRight ? abs(other.minX - frame.maxX) < 2 : abs(other.maxX - frame.minX) < 2
            let overlap = min(other.maxY, frame.maxY) - max(other.minY, frame.minY)
            return touching && overlap > 50
        }
    }

    /// The x on another strip (meters from its center) that shows the same spot on the
    /// desktop as `x` on this strip. Strips are centered on x = 0.
    nonisolated static func transferX(_ x: Float, from: NSRect, to: NSRect, pointsPerMeter: Float) -> Float {
        let globalX = from.midX + CGFloat(x * pointsPerMeter)
        return Float(globalX - to.midX) / pointsPerMeter
    }

    // MARK: Strips

    private func rebuildStrips() {
        var seen = Set<CGDirectDisplayID>()
        var homeless: [DogController] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            seen.insert(id)
            let geometry = Self.geometry(screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
                                         ground: settings.settings.ground)
            if let strip = strips[id] {
                strip.update(geometry: geometry, screenFrame: screen.frame, visibleTop: screen.visibleFrame.maxY)
            } else {
                do {
                    let strip = try Strip(geometry: geometry, screenFrame: screen.frame,
                                          visibleTop: screen.visibleFrame.maxY, device: device)
                    strip.contextProvider = { [weak self] strip in self?.context(for: strip) ?? DogContext(walkable: -1...1) }
                    strip.onDogLeft = { [weak self] dog, strip, right in self?.move(dog, from: strip, towardRight: right) }
                    strip.setVisible(visible)
                    strips[id] = strip
                } catch {
                    debugLog("could not create strip: \(error)")
                }
            }
        }
        for id in strips.keys where !seen.contains(id) {
            if let strip = strips[id] {
                homeless += strip.dogs
                strip.close()
            }
            strips[id] = nil
        }
        // Dogs from a display that went away drop in on the main display.
        if let home = mainStrip {
            for dog in homeless {
                let context = home.context
                let x = Float.random(in: context.walkable)
                dog.shift(by: x - dog.behavior.x)
                home.add(dog)
                dog.handle(.dropped(height: 0.5), context: context)
            }
        }
    }

    private var mainStrip: Strip? {
        NSScreen.screens.first?.displayID.flatMap { strips[$0] }
    }

    private func neighborStrip(of strip: Strip, towardRight: Bool) -> Strip? {
        let all = Array(strips.values)
        return Self.neighbor(of: strip.screenFrame, among: all.map(\.screenFrame), towardRight: towardRight).map { all[$0] }
    }

    private func context(for strip: Strip) -> DogContext {
        let half = strip.renderer.halfWidthMeters
        let left = neighborStrip(of: strip, towardRight: false) != nil
        let right = neighborStrip(of: strip, towardRight: true) != nil
        let low = left ? -half : -half + Self.edgeMargin
        let high = right ? half : half - Self.edgeMargin
        return DogContext(walkable: min(low, high)...max(low, high), hour: Self.hourNow(),
                          exitLeft: left, exitRight: right)
    }

    /// Hands a dog to the display it walked onto, at the same spot on the desktop.
    private func move(_ dog: DogController, from: Strip, towardRight: Bool) {
        guard let to = neighborStrip(of: from, towardRight: towardRight) else { return }
        let newX = Self.transferX(dog.behavior.x, from: from.panel.frame, to: to.panel.frame,
                                  pointsPerMeter: from.renderer.pointsPerMeter)
        from.remove(dog)
        dog.shift(by: newX - dog.behavior.x)
        to.add(dog)
        debugLog("\(dog.pet.definition.id) walked to the display on the \(towardRight ? "right" : "left")")
    }

    private static var hourCache: (hour: Double, checked: Date) = (12, .distantPast)

    /// Local time of day in hours. Read from the calendar at most once a minute.
    private static func hourNow() -> Double {
        let now = Date()
        if now.timeIntervalSince(hourCache.checked) > 60 {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
            hourCache = (Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60, now)
        }
        return hourCache.hour
    }

    // MARK: Dogs

    private func addDogs() {
        guard let resources = DebugOptions.resources, let strip = mainStrip else { return }
        do {
            let pet = try Pet.load(id: DebugOptions.petID, resources: resources, device: device)
            let seed = UInt64(Date().timeIntervalSince1970 * 1000)
            strip.add(DogController(pet: pet, x: 0, seed: seed))
        } catch {
            debugLog("pet failed to load: \(error)")
        }
    }

    // MARK: Mouse

    private func pollMouse() {
        let mouse = NSEvent.mouseLocation
        var near = false
        for strip in strips.values {
            if strip.panel.frame.insetBy(dx: -60, dy: -320).contains(mouse) { near = true }
            strip.updatePointer(mouse: mouse)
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
