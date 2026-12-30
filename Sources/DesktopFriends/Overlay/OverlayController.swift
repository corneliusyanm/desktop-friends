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
    /// A dog going to a display above or below walks this far (meters) past the end, which is
    /// just out of view, and comes in from the same distance outside the other display.
    nonisolated static let leaveDistance: Float = 0.45

    struct Geometry: Equatable {
        var frame: NSRect
        /// Points from the frame's bottom to the ground line.
        var groundOffset: CGFloat
    }

    private let device: MTLDevice
    private let settings: SettingsStore
    private let sound: SoundPlayer
    private var assets: [String: ModelAsset] = [:]
    /// The dog that noticed the distraction first and does the staring.
    private weak var watchDog: DogController?
    private var barkTimer: Timer?
    private var strips: [CGDirectDisplayID: Strip] = [:]
    private var visible = true
    private var mouseTimer: Timer?
    private var mouseInterval: TimeInterval = 0
    private var screenObserver: NSObjectProtocol?

    init(settings: SettingsStore, sound: SoundPlayer) {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal is not available") }
        self.device = device
        self.settings = settings
        self.sound = sound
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

    /// A setting that places strips changed (ground, height, dog sizes): redo them.
    func layoutChanged() {
        rebuildStrips()
    }

    // MARK: Geometry (pure, unit tested)

    /// Where a screen's strip goes. On top of the Dock: the bottom of the visible area (which
    /// also leaves out a Dock on the left or right). Screen edge: the bottom of the screen.
    nonisolated static func geometry(screenFrame: NSRect, visibleFrame: NSRect, ground: AppSettings.Ground,
                                     height: CGFloat = stripHeight) -> Geometry {
        let area = ground == .dockTop ? visibleFrame : screenFrame
        let groundY = area.minY
        let bottom = max(screenFrame.minY, groundY - groundMargin)
        let offset = groundY - bottom
        return Geometry(
            frame: NSRect(x: area.minX, y: bottom, width: area.width, height: height + offset),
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

    /// Index of the screen above or below `frame` that dogs walk to from its right (or left)
    /// end, as if the two were side by side. With several, going right enters the leftmost one
    /// and going left the rightmost one, so walking on in one direction visits them all.
    nonisolated static func stackedNeighbor(of frame: NSRect, among frames: [NSRect], towardRight: Bool) -> Int? {
        let stacked = frames.indices.filter { i in
            let other = frames[i]
            guard other != frame else { return false }
            let touching = abs(other.minY - frame.maxY) < 2 || abs(other.maxY - frame.minY) < 2
            return touching && min(other.maxX, frame.maxX) - max(other.minX, frame.minX) > 50
        }
        return towardRight ? stacked.min { frames[$0].minX < frames[$1].minX } : stacked.max { frames[$0].maxX < frames[$1].maxX }
    }

    /// Index of the screen a global point is on (nil in a gap between screens).
    nonisolated static func screenIndex(at point: NSPoint, among frames: [NSRect]) -> Int? {
        frames.firstIndex { NSMouseInRect(point, $0, false) }
    }

    /// The x on another strip (meters from its center) that shows the same spot on the
    /// desktop as `x` on this strip. Strips are centered on x = 0 and may draw dogs at
    /// different sizes (points per meter).
    nonisolated static func transferX(_ x: Float, from: NSRect, to: NSRect, pointsPerMeter: Float, toPointsPerMeter: Float) -> Float {
        let globalX = from.midX + CGFloat(x * pointsPerMeter)
        return Float(globalX - to.midX) / toPointsPerMeter
    }

    // MARK: Strips

    private func rebuildStrips() {
        var seen = Set<CGDirectDisplayID>()
        var homeless: [DogController] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            seen.insert(id)
            let saved = settings.settings
            let geometry = Self.geometry(screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
                                         ground: saved.ground, height: CGFloat(min(max(saved.stripHeight, 120), 400)))
            defer { strips[id]?.setPointsPerMeter(Float(230 * saved.size(onScreen: screen.localizedName))) }
            if let strip = strips[id] {
                strip.update(geometry: geometry, screenFrame: screen.frame, visibleTop: screen.visibleFrame.maxY)
            } else {
                do {
                    let strip = try Strip(geometry: geometry, screenFrame: screen.frame,
                                          visibleTop: screen.visibleFrame.maxY, device: device)
                    strip.contextProvider = { [weak self] strip in self?.context(for: strip) ?? DogContext(walkable: -1...1) }
                    strip.onDogLeft = { [weak self] dog, strip, right in self?.move(dog, from: strip, towardRight: right) }
                    strip.onCarry = { [weak self] dog, mouse in self?.carry(dog, to: mouse) }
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

    /// Where a dog goes when it walks off an end: the display beside this one, or else one
    /// above or below it (`stacked`).
    private func neighborStrip(of strip: Strip, towardRight: Bool) -> (strip: Strip, stacked: Bool)? {
        let all = Array(strips.values)
        let frames = all.map(\.screenFrame)
        if let i = Self.neighbor(of: strip.screenFrame, among: frames, towardRight: towardRight) { return (all[i], false) }
        return Self.stackedNeighbor(of: strip.screenFrame, among: frames, towardRight: towardRight).map { (all[$0], true) }
    }

    private func context(for strip: Strip) -> DogContext {
        let half = strip.renderer.halfWidthMeters
        let roams = settings.settings.walksBetweenScreens
        let left = roams ? neighborStrip(of: strip, towardRight: false) : nil
        let right = roams ? neighborStrip(of: strip, towardRight: true) : nil
        let low = left != nil ? -half : -half + Self.edgeMargin
        let high = right != nil ? half : half - Self.edgeMargin
        return DogContext(walkable: min(low, high)...max(low, high), hour: Self.hourNow(),
                          exitLeft: left != nil, exitRight: right != nil,
                          leaveLeft: left?.stacked == true ? Self.leaveDistance : 0,
                          leaveRight: right?.stacked == true ? Self.leaveDistance : 0)
    }

    /// Hands a dog to the display it walked onto: at the same spot on the desktop when the
    /// displays are side by side, from just outside the opposite end when they are stacked.
    private func move(_ dog: DogController, from: Strip, towardRight: Bool) {
        guard let (to, stacked) = neighborStrip(of: from, towardRight: towardRight) else { return }
        let outside = to.renderer.halfWidthMeters + Self.leaveDistance - 0.02
        let newX = stacked ? (towardRight ? -outside : outside)
            : Self.transferX(dog.behavior.x, from: from.panel.frame, to: to.panel.frame,
                             pointsPerMeter: from.renderer.pointsPerMeter, toPointsPerMeter: to.renderer.pointsPerMeter)
        from.remove(dog)
        dog.shift(by: newX - dog.behavior.x)
        to.add(dog)
        debugLog("\(dog.pet.definition.id) walked off the \(towardRight ? "right" : "left") end to another display")
    }

    /// Moves a held dog to the display under the cursor. Works for any arrangement (side by
    /// side or stacked). Returns the strip the dog is on afterwards.
    private func carry(_ dog: DogController, to mouse: NSPoint) -> Strip? {
        let all = Array(strips.values)
        let from = all.first { $0.dogs.contains { $0 === dog } }
        guard let to = Self.screenIndex(at: mouse, among: all.map(\.screenFrame)).map({ all[$0] }), to !== from else { return from }
        from?.remove(dog)
        to.add(dog)
        debugLog("\(dog.pet.definition.id) carried to another display")
        return to
    }

    /// Where treats and balls land: the main display, or another one if no dog is there.
    private var playStrip: Strip? {
        guard let main = mainStrip, main.dogs.isEmpty else { return mainStrip }
        return strips.values.first { !$0.dogs.isEmpty } ?? main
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

    /// The pets on screen now, as settings (or `DF_PET`) ask.
    private func addDogs() {
        let ids = DebugOptions.env["DF_PET"].map { $0.split(separator: ",").map(String.init) } ?? settings.settings.pets
        guard let strip = mainStrip else { return }
        let range = strip.context.walkable
        for (i, id) in ids.enumerated() {
            let spot = range.lowerBound + (range.upperBound - range.lowerBound) * (Float(i) + 0.5) / Float(ids.count)
            addDog(id, x: ids.count == 1 ? 0 : spot, seedOffset: UInt64(i))
        }
    }

    private func addDog(_ id: String, x: Float, seedOffset: UInt64 = 0) {
        guard let resources = DebugOptions.resources, let strip = mainStrip else { return }
        do {
            let definition = try PetDefinition.load(from: resources.appending(path: "Pets/\(id)/pet.json"))
            // Dogs that share a model share its GPU buffers.
            let asset = try assets[definition.model]
                ?? ModelAsset(data: ModelData.load(from: resources.appending(path: "Models/\(definition.model)")), device: device)
            assets[definition.model] = asset
            let seed = UInt64.random(in: 0...UInt64.max) &+ seedOffset
            let dog = DogController(pet: Pet(definition: definition, asset: asset), x: x, seed: seed, liveliness: settings.settings.dogsEnergy)
            dog.onBark = { [weak self] dog in self?.sound.play(dog.pet.definition.sounds?["bark"]) }
            strip.add(dog)
        } catch {
            debugLog("pet \(id) failed to load: \(error)")
        }
    }

    /// Settings changed which dogs are shown: take away the hidden ones, add the new ones.
    func petsChanged() {
        let wanted = settings.settings.pets
        var shown = Set<String>()
        for strip in strips.values {
            for dog in strip.dogs {
                let id = dog.pet.definition.id
                if wanted.contains(id) { shown.insert(id) } else { strip.remove(dog) }
            }
        }
        for id in wanted where !shown.contains(id) {
            if let range = mainStrip?.context.walkable { addDog(id, x: Float.random(in: range)) }
        }
        // Free models no dog uses anymore.
        let used = Set(strips.values.flatMap { $0.dogs.map(\.pet.definition.model) })
        assets = assets.filter { used.contains($0.key) }
    }

    /// The "Dogs' Energy" setting changed.
    func energyChanged() {
        forEachDog { dog, _ in dog.setLiveliness(settings.settings.dogsEnergy) }
    }

    /// Runs `body` for every dog with the strip it is on.
    private func forEachDog(_ body: (DogController, Strip) -> Void) {
        for strip in strips.values {
            for dog in strip.dogs { body(dog, strip) }
            strip.wake()
        }
    }

    // MARK: Watcher reactions

    /// Acts out the escalation: notice, walk to the center and stare, bark together, relax.
    func handle(_ event: EscalationEvent) {
        switch event {
        case .entered(.notice):
            // The dog nearest to the cursor notices first.
            let mouse = NSEvent.mouseLocation
            var best: (dog: DogController, strip: Strip, distance: CGFloat)?
            forEachDog { dog, strip in
                let local = strip.renderer.viewPoint(forWorld: SIMD3(dog.behavior.x, 0, 0))
                let distance = hypot(strip.panel.frame.minX + local.x - mouse.x, strip.panel.frame.minY - mouse.y)
                if best == nil || distance < best!.distance { best = (dog, strip, distance) }
            }
            watchDog = best?.dog
            if let best { best.dog.handle(.alert(true), context: best.strip.context) }
        case .entered(.stare):
            forEachDog { dog, strip in
                if dog === watchDog { dog.handle(.stare(atX: 0), context: strip.context) }
            }
        case .entered(.bark):
            barkAll()
            barkTimer?.invalidate()
            barkTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.barkAll() }
            }
        case .relaxed:
            barkTimer?.invalidate()
            barkTimer = nil
            watchDog = nil
            forEachDog { dog, strip in dog.handle(.alert(false), context: strip.context) }
        case .entered:
            break
        }
    }

    private func barkAll() {
        forEachDog { dog, strip in
            dog.handle(.alert(true), context: strip.context)
            dog.handle(.bark, context: strip.context)
        }
    }

    /// The dogs run over and wag when you come back after a long time away.
    func greetReturn() {
        var slot: Float = -0.6
        forEachDog { dog, strip in
            let cursor = strip.renderer.worldPoint(
                forView: CGPoint(x: NSEvent.mouseLocation.x - strip.panel.frame.minX, y: 0), depth: 0).x
            dog.handle(.greet(atX: cursor + slot), context: strip.context)
            slot += 0.6
        }
    }

    /// Focus session: dogs nap while you focus, then wake up and play.
    func setNapping(_ napping: Bool) {
        var slot: Float = -0.6
        forEachDog { dog, strip in
            if napping {
                dog.handle(.nap, context: strip.context)
            } else {
                dog.handle(.wake, context: strip.context)
                dog.handle(.greet(atX: slot), context: strip.context)
                slot += 0.6
            }
        }
    }

    /// A treat lands near the cursor (or the middle); the nearest dog runs to it.
    func giveTreat() {
        guard let strip = playStrip else { return }
        let context = strip.context
        let spot = Float.random(in: context.walkable.lowerBound * 0.5...context.walkable.upperBound * 0.5)
        if let dog = strip.dogs.min(by: { abs($0.behavior.x - spot) < abs($1.behavior.x - spot) }) {
            strip.renderer.dropProp(atX: spot, treat: true)
            dog.handle(.treat(atX: spot), context: context)
        }
        strip.wake()
    }

    /// A ball lands somewhere on the main strip; every dog chases it.
    func throwBall() {
        guard let strip = playStrip else { return }
        let context = strip.context
        let spot = Float.random(in: context.walkable.lowerBound * 0.8...context.walkable.upperBound * 0.8)
        strip.renderer.dropProp(atX: spot, treat: false)
        var slot: Float = -0.6
        for dog in strip.dogs {
            dog.handle(.greet(atX: spot + slot), context: context)
            slot += 0.6
        }
        strip.wake()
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
