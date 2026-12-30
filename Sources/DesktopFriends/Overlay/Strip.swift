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
    /// A held dog is at this global point: moves it to the display under the cursor if needed
    /// and returns the strip it is on now.
    var onCarry: ((DogController, _ mouse: NSPoint) -> Strip?)?

    /// Top of the screen's usable area (global points). A held dog can be lifted up to here.
    private var visibleTop: CGFloat
    private var normalFrame: NSRect
    private var expanded = false
    private var gesture: Gesture?
    private var hoveredDog: DogController?
    /// The cursor's x in meters while it is low on this screen.
    private var cursorX: Float?

    /// What the mouse is doing to a dog since the button went down.
    private enum Gesture {
        /// Not decided yet: a click, a petting stroke, or a pick up.
        case pending(DogController, start: CGPoint)
        /// Stroking back and forth over the dog. `extreme` is the farthest x reached in the
        /// current direction; coming back 10 pt from it counts as one stroke.
        case petting(DogController, start: CGPoint, extreme: CGFloat, direction: Int)
        /// Holding the dog. `grab` is the cursor's offset from the dog (meters).
        case dragging(DogController, grab: SIMD2<Float>)

        var dog: DogController {
            switch self {
            case .pending(let d, _), .petting(let d, _, _, _), .dragging(let d, _): d
            }
        }
    }

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var framesSinceWake = 0
    private var currentFPS = 0
    private var stats = FrameStats()

    init(geometry: OverlayController.Geometry, screenFrame: NSRect, visibleTop: CGFloat, device: MTLDevice) throws {
        self.screenFrame = screenFrame
        self.visibleTop = visibleTop
        normalFrame = geometry.frame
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
        view.onMouseDragged = { [weak self] event, point in self?.mouseDragged(event, at: point) }
        view.onMouseUp = { [weak self] event, point in self?.mouseUp(event, at: point) }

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
        wake()  // draw once more without it, or its last frame would stay on screen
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

    func update(geometry: OverlayController.Geometry, screenFrame: NSRect, visibleTop: CGFloat) {
        self.screenFrame = screenFrame
        self.visibleTop = visibleTop
        normalFrame = geometry.frame
        renderer.groundOffset = Float(geometry.groundOffset)
        setExpanded(expanded, force: true)
        wake()
    }

    /// Grows the panel to the top of the screen while a dog is held or falling, so it can be
    /// lifted high, and shrinks it back after. The bottom edge never moves, so the ground and
    /// every world position stay put.
    private func setExpanded(_ on: Bool, force: Bool = false) {
        guard on != expanded || force else { return }
        expanded = on
        var frame = normalFrame
        if on { frame.size.height = max(normalFrame.height, visibleTop - normalFrame.minY) }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
    }

    /// How big dogs are drawn here. Keeps each dog where it is on the screen.
    func setPointsPerMeter(_ value: Float) {
        let old = renderer.pointsPerMeter
        guard abs(value - old) > 0.01 else { return }
        renderer.pointsPerMeter = value
        for dog in dogs { dog.shift(by: dog.behavior.x * (old / value - 1)) }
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
        // The cursor is "down here" when it is on this screen and low: affectionate dogs may
        // walk over from anywhere on the strip.
        let low = local.x >= 0 && local.x <= panel.frame.width && local.y > -40 && local.y < normalFrame.height + 260
        cursorX = low ? renderer.worldPoint(forView: local, depth: 0).x : nil
        var overDog = false
        var hovered: DogController?
        for dog in dogs {
            guard let rect = renderer.viewRect(of: dog.pet) else { continue }
            if rect.contains(local), renderer.hitTest(dog.pet, at: local) {
                overDog = true
                hovered = dog
            }
            let near = abs(local.x - rect.midX) < 260 && local.y > -40 && local.y < panel.frame.height + 260
            if near { dog.cursorWorld = renderer.worldPoint(forView: local, depth: 0.5) }
            if near != dog.cursorIsNear {
                dog.setCursorNear(near, context: context)
                wake()
            }
        }
        for dog in dogs { dog.setHovered(dog === hovered, context: context) }
        if gesture != nil || dogs.contains(where: { $0.state == .dragged }) {
            setCursor(.closedHand)
            return  // keep taking mouse events until the button goes up
        }
        if hovered != nil {
            setCursor(.openHand)
        } else if hoveredDog != nil {
            setCursor(nil)
        }
        if hovered !== hoveredDog { wake() }
        hoveredDog = hovered
        if panel.ignoresMouseEvents == overDog {
            panel.ignoresMouseEvents = !overDog
            debugLog(overDog ? "cursor over a dog: panel takes clicks" : "cursor off dogs: clicks pass through")
        }
    }

    private func setCursor(_ cursor: NSCursor?) {
        view.hoverCursor = cursor
        (cursor ?? .arrow).set()
    }

    // MARK: Click, pet, drag

    private func mouseDown(_ event: NSEvent, at point: NSPoint) {
        guard let dog = dogs.last(where: { renderer.hitTest($0.pet, at: point, slack: 6) }) else { return }
        gesture = .pending(dog, start: point)
        setCursor(.closedHand)
        wake()
    }

    private func mouseDragged(_ event: NSEvent, at point: NSPoint) {
        guard let gesture else { return }
        let context = self.context
        switch gesture {
        case .pending(let dog, let start):
            let dx = point.x - start.x, dy = point.y - start.y
            if dy > 14, dy > abs(dx) {
                startDrag(dog, at: point, context: context)
            } else if abs(dx) > 6 {
                self.gesture = .petting(dog, start: start, extreme: point.x, direction: dx > 0 ? 1 : -1)
            }
        case .petting(let dog, let start, var extreme, var direction):
            if point.y - start.y > 40 {
                startDrag(dog, at: point, context: context)  // pulled up: pick it up instead
                return
            }
            let ahead = (point.x - extreme) * CGFloat(direction)
            if ahead > 0 {
                extreme = point.x
            } else if ahead < -10 {
                // Came back far enough: that is one stroke.
                direction = -direction
                extreme = point.x
                let onDog = renderer.viewRect(of: dog.pet)?.insetBy(dx: -24, dy: -24).contains(point) ?? false
                if onDog {
                    dog.handle(.petted, context: context)
                    renderer.spawnHeart(near: dog.pet.headWorldPosition + SIMD3(0, 0.05, 0))
                    debugLog("\(dog.pet.definition.id) petted, happiness \(String(format: "%.2f", dog.behavior.happiness))")
                }
            }
            self.gesture = .petting(dog, start: start, extreme: extreme, direction: direction)
        case .dragging(let dog, let grab):
            // This strip gets the mouse events until the button goes up, even when the dog has
            // been carried to another display's strip.
            let mouse = globalPoint(point)
            (onCarry?(dog, mouse) ?? self).carry(dog, to: mouse, grab: grab)
        }
        wake()
    }

    private func globalPoint(_ point: CGPoint) -> NSPoint {
        NSPoint(x: panel.frame.minX + point.x, y: panel.frame.minY + point.y)
    }

    /// Holds a dog that is on this strip under the cursor (global point).
    private func carry(_ dog: DogController, to mouse: NSPoint, grab: SIMD2<Float>) {
        let local = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        let world = renderer.worldPoint(forView: local, depth: 0)
        let walkable = context.walkable
        setExpanded(true)
        dog.hold(x: min(max(world.x - grab.x, walkable.lowerBound), walkable.upperBound), height: world.y - grab.y)
        wake()
    }

    private func startDrag(_ dog: DogController, at point: CGPoint, context: DogContext) {
        let world = renderer.worldPoint(forView: point, depth: 0)
        let grab = SIMD2(world.x - dog.behavior.x, world.y - dog.behavior.height)
        dog.handle(.dragStarted, context: context)
        // The dog you pick up comes to the front and stays there.
        dog.pet.drawOrder = (dogs.map(\.pet.drawOrder).min() ?? 0) - 1
        setExpanded(true)
        gesture = .dragging(dog, grab: grab)
        debugLog("\(dog.pet.definition.id) picked up")
    }

    private func mouseUp(_ event: NSEvent, at point: NSPoint) {
        guard let gesture else { return }
        self.gesture = nil
        let context = self.context
        switch gesture {
        case .pending(let dog, _):
            debugLog("click \(event.clickCount) on \(dog.pet.definition.id)")
            dog.handle(event.clickCount >= 2 ? .doubleClicked : .clicked, context: context)
        case .petting:
            break
        case .dragging(let dog, _):
            let host = onCarry?(dog, globalPoint(point)) ?? self
            dog.handle(.dropped(height: dog.behavior.height), context: host.context)
            host.wake()
            debugLog("\(dog.pet.definition.id) dropped from \(String(format: "%.2f", dog.behavior.height)) m")
        }
        setCursor(.openHand)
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
            var own = context
            own.others = dogs.filter { $0 !== dog }.map(\.behavior.x)
            own.moving = dogs.filter { $0 !== dog && ($0.state == .wander || $0.state == .run) }.count
            own.cursorX = cursorX
            own.resting = dogs.filter { $0 !== dog && ($0.state == .lie || $0.state == .sleep) }.map(\.behavior.x)
            dog.update(dt: dt, context: own)
            renderer.keepInView(dog.pet, dt: dt)
        }
        renderer.updateHearts(dt: dt)
        renderer.render(into: view.metalLayer)
        stats.record(cpu: CACurrentMediaTime() - start, at: now)
        framesSinceWake += 1

        for dog in dogs {
            let x = dog.behavior.x
            if context.exitRight, x > context.walkable.upperBound + context.leaveRight {
                onDogLeft?(dog, self, true)
            } else if context.exitLeft, x < context.walkable.lowerBound - context.leaveLeft {
                onDogLeft?(dog, self, false)
            }
        }

        if expanded, gesture == nil, !dogs.contains(where: { $0.state == .dragged || $0.state == .falling }) {
            setExpanded(false)
        }

        var wanted = dogs.map(\.framesPerSecond).max() ?? 0
        if renderer.hasHearts { wanted = max(wanted, 30) }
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
