import AppKit
import Metal
import QuartzCore

/// One display's strip: the panel, its Metal view, the renderer, the frame loop and the dogs
/// on it.
@MainActor
final class Strip: NSObject {
    let panel: OverlayPanel
    let view: StripView
    let renderer: StripRenderer
    /// The screen's full frame in global coordinates.
    private(set) var screenFrame: NSRect
    private(set) var dogs: [DogController] = []
    private(set) var isVisible = true
    /// What the dogs here should know (walkable range, neighbor displays, time of day).
    var contextProvider: ((Strip) -> DogContext)?
    /// A dog walked past an edge that leads to another display.
    var onDogLeft: ((DogController, Strip, _ towardRight: Bool) -> Void)?

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var framesSinceWake = 0
    private var currentFPS = 0
    private var stats = FrameStats()

    init(geometry: OverlayController.Geometry, screenFrame: NSRect, device: MTLDevice) throws {
        self.screenFrame = screenFrame
        panel = OverlayPanel(frame: geometry.frame)
        view = StripView(frame: NSRect(origin: .zero, size: geometry.frame.size))
        StripRenderer.configure(view.metalLayer, device: device)
        renderer = try StripRenderer(device: device)
        super.init()

        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        renderer.groundOffset = Float(geometry.groundOffset)
        renderer.resize(to: geometry.frame.size)
        view.onSizeChange = { [weak self] size in self?.sizeChanged(size) }
        view.onMouseDown = { [weak self] event, point in self?.mouseDown(event, at: point) }

        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        setFrameRate(30)
        panel.orderFrontRegardless()
    }

    var context: DogContext {
        contextProvider?(self) ?? DogContext(walkable: -1...1)
    }

    func add(_ dog: DogController) {
        dogs.append(dog)
        renderer.pets = dogs.map(\.pet)
        wake()
    }

    func remove(_ dog: DogController) {
        dogs.removeAll { $0 === dog }
        renderer.pets = dogs.map(\.pet)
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
            lastTimestamp = nil
        }
    }

    func update(geometry: OverlayController.Geometry, screenFrame: NSRect) {
        self.screenFrame = screenFrame
        renderer.groundOffset = Float(geometry.groundOffset)
        if panel.frame != geometry.frame {
            panel.setFrame(geometry.frame, display: false)
        }
        wake()
    }

    func close() {
        displayLink?.invalidate()
        panel.orderOut(nil)
    }

    // MARK: Pointer

    /// Click-through everywhere except over a dog, and tells dogs whether the cursor is near.
    /// Called by the mouse poller with the global mouse position.
    func updatePointer(mouse: NSPoint) {
        guard isVisible else { return }
        let local = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        let context = self.context
        var overDog = false
        for dog in dogs {
            guard let rect = renderer.viewRect(of: dog.pet) else { continue }
            if rect.contains(local) { overDog = true }
            let near = abs(local.x - rect.midX) < 260 && local.y > -40 && local.y < panel.frame.height + 260
            if near { dog.cursorWorld = renderer.worldPoint(forView: local, depth: 0.5) }
            if near != dog.cursorIsNear {
                dog.setCursorNear(near, context: context)
                wake()
            }
        }
        if panel.ignoresMouseEvents == overDog {
            panel.ignoresMouseEvents = !overDog
            debugLog(overDog ? "cursor over a dog: panel takes clicks" : "cursor off dogs: clicks pass through")
        }
    }

    private func mouseDown(_ event: NSEvent, at point: NSPoint) {
        guard let dog = dogs.last(where: { renderer.viewRect(of: $0.pet)?.contains(point) ?? false }) else { return }
        debugLog("click \(event.clickCount) on \(dog.pet.definition.id)")
        dog.handle(event.clickCount >= 2 ? .doubleClicked : .clicked, context: context)
        wake()
    }

    // MARK: Frame loop

    private func sizeChanged(_ size: CGSize) {
        renderer.resize(to: size)
        wake()
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let fallback = 1 / Double(max(currentFPS, 1))
        let dt = min(max(now - (lastTimestamp ?? now - fallback), 0), 0.1)
        lastTimestamp = now

        let start = CACurrentMediaTime()
        let context = self.context
        for dog in dogs {
            dog.update(dt: dt, context: context)
        }
        renderer.render(into: view.metalLayer)
        stats.record(cpu: CACurrentMediaTime() - start, at: now)
        framesSinceWake += 1

        for dog in dogs {
            let x = dog.behavior.x
            if context.exitRight, x > context.walkable.upperBound {
                onDogLeft?(dog, self, true)
            } else if context.exitLeft, x < context.walkable.lowerBound {
                onDogLeft?(dog, self, false)
            }
        }

        let wanted = dogs.map(\.framesPerSecond).max() ?? 0
        if wanted == 0 {
            // Nothing here moves (no dogs): draw a couple of frames to clear, then stop.
            if framesSinceWake >= 2 {
                displayLink?.isPaused = true
                lastTimestamp = nil
                currentFPS = 0
            }
        } else if wanted != currentFPS {
            setFrameRate(wanted)
        }
    }

    private func setFrameRate(_ fps: Int) {
        currentFPS = fps
        let rate = Float(fps)
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }

    func wake() {
        framesSinceWake = 0
        guard isVisible else { return }
        if currentFPS == 0 { setFrameRate(30) }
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
