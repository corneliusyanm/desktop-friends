import AppKit
import Metal
import QuartzCore
import RealityKit

/// One display's strip: the panel, its Metal view, the renderer, the frame loop and the pet on it.
@MainActor
final class Strip: NSObject {
    let panel: OverlayPanel
    let view: StripView
    let renderer: StripRenderer
    private(set) var isVisible = true
    private(set) var brain: SpikeBrain?

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var pausedAt: CFTimeInterval?
    private var framesSinceWake = 0
    private var currentFPS = 0
    private var wakeTimer: Timer?
    private var stats = FrameStats()

    init(frame: NSRect, device: MTLDevice) throws {
        panel = OverlayPanel(frame: frame)
        view = StripView(frame: NSRect(origin: .zero, size: frame.size))
        StripRenderer.configure(view.metalLayer, device: device)
        renderer = try StripRenderer(device: device)
        super.init()

        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        renderer.resize(to: frame.size)
        view.onSizeChange = { [weak self] size in self?.sizeChanged(size) }
        view.onMouseDown = { [weak self] point in self?.mouseDown(at: point) }

        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        setFrameRate(DebugOptions.walkFPS)
        panel.orderFrontRegardless()
    }

    func attach(_ pet: PetModel) {
        renderer.scene.addChild(pet.root)
        let brain = SpikeBrain(pet: pet)
        brain.halfRange = walkableHalfWidth
        self.brain = brain
        wake()
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        if visible {
            panel.orderFrontRegardless()
            wake()
        } else {
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            displayLink?.isPaused = true
            pausedAt = pausedAt ?? CACurrentMediaTime()
            wakeTimer?.invalidate()
        }
    }

    func updateFrame(_ frame: NSRect) {
        panel.setFrame(frame, display: false)
    }

    func close() {
        displayLink?.invalidate()
        wakeTimer?.invalidate()
        panel.orderOut(nil)
    }

    // MARK: Click-through

    /// Strip-local rectangle (points) the pet covers.
    var petRect: CGRect? {
        guard let brain else { return nil }
        return renderer.viewRect(of: brain.pet.root)
    }

    /// Lets clicks through everywhere except over the pet. Called by the mouse poller.
    func updateClickThrough(mouse: NSPoint) {
        guard isVisible else { return }
        let local = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        let overPet = petRect?.insetBy(dx: -4, dy: -4).contains(local) ?? false
        if panel.ignoresMouseEvents == overPet {
            panel.ignoresMouseEvents = !overPet
            debugLog(overPet ? "cursor over pet: panel takes clicks" : "cursor off pet: clicks pass through")
        }
    }

    private func mouseDown(at point: NSPoint) {
        debugLog("click on pet at \(point)")
        brain?.hop()
        wake()
    }

    // MARK: Frame loop

    private var walkableHalfWidth: Float { max(0.2, renderer.halfWidthMeters - 0.45) }

    private func sizeChanged(_ size: CGSize) {
        renderer.resize(to: size)
        brain?.halfRange = walkableHalfWidth
        wake()
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let fallback = 1 / Double(max(currentFPS, 1))
        let dt = min(max(now - (lastTimestamp ?? now - fallback), 0), 0.1)
        lastTimestamp = now

        let start = CACurrentMediaTime()
        brain?.update(dt)
        renderer.render(into: view.metalLayer, deltaTime: dt)
        stats.record(cpu: CACurrentMediaTime() - start, at: now)
        framesSinceWake += 1

        let wanted = brain?.preferredFPS ?? 0
        if wanted == 0 {
            // Draw a few frames so the last pose lands, then stop drawing.
            if framesSinceWake >= 3 { pauseUntilNextChange() }
        } else if wanted != currentFPS {
            setFrameRate(wanted)
        }
    }

    private func setFrameRate(_ fps: Int) {
        currentFPS = fps
        let rate = Float(fps)
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }

    private func pauseUntilNextChange() {
        displayLink?.isPaused = true
        pausedAt = CACurrentMediaTime()
        lastTimestamp = nil
        currentFPS = 0
        debugLog("rendering paused")
        wakeTimer?.invalidate()
        let delay = brain?.secondsUntilChange ?? .infinity
        guard delay.isFinite else { return }
        wakeTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, delay), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake() }
        }
    }

    func wake() {
        wakeTimer?.invalidate()
        wakeTimer = nil
        if let pausedAt {
            brain?.skip(CACurrentMediaTime() - pausedAt)
            self.pausedAt = nil
            debugLog("rendering resumed")
        }
        framesSinceWake = 0
        guard isVisible else { return }
        if currentFPS == 0 { setFrameRate(DebugOptions.walkFPS) }
        displayLink?.isPaused = false
    }
}

/// Prints frame rate and main-thread time per frame every 5 seconds when `DF_DEBUG=1`.
struct FrameStats {
    private var windowStart: CFTimeInterval = 0
    private var frames = 0
    private var cpu: CFTimeInterval = 0

    mutating func record(cpu frameCPU: CFTimeInterval, at time: CFTimeInterval) {
        guard DebugOptions.verbose else { return }
        if windowStart == 0 { windowStart = time }
        frames += 1
        cpu += frameCPU
        let elapsed = time - windowStart
        guard elapsed >= 5 else { return }
        debugLog(String(format: "%.1f fps, %.2f ms main-thread time per frame",
                        Double(frames) / elapsed, cpu / Double(frames) * 1000))
        windowStart = time
        frames = 0
        cpu = 0
    }
}
