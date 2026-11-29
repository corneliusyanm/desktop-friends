import AppKit
import Metal
import QuartzCore
import RealityKit

/// Renders one strip's RealityKit scene with `RealityRenderer`.
///
/// We drive the frame loop ourselves, so we choose the frame rate and can stop drawing
/// entirely when nothing moves. `ARView` and `RealityView` do not offer that control.
///
/// World layout: meters, y up, ground plane at y = 0, dogs walk along x near z = 0.
/// The camera is orthographic, so a dog looks the same anywhere on a very wide strip.
@MainActor
final class StripRenderer {
    let device: MTLDevice
    let renderer: RealityRenderer
    /// Root for everything drawn in this strip.
    let scene = Entity()
    private let camera = Entity()

    /// Screen points per world meter. Sets how big the dogs look.
    var pointsPerMeter: Float = 230 { didSet { updateCamera() } }
    /// Points between the strip's bottom edge and the ground line where paws touch.
    var groundOffset: Float = 6 { didSet { updateCamera() } }
    /// Downward camera tilt in radians. A little tilt shows the dogs' backs and reads as 3D.
    var pitch: Float = DebugOptions.pitchDegrees * .pi / 180 { didSet { updateCamera() } }

    /// `OrthographicCameraComponent.scale` equals the visible height in meters times this.
    /// Measured in M0 with a 0.5 m reference cube (`DF_SNAPSHOT_CUBE=1`): scale is the
    /// half height, so the factor is 0.5.
    static let orthoScaleFactor: Float = 0.5

    private(set) var viewSize: CGSize = .zero

    init(device: MTLDevice) throws {
        self.device = device
        renderer = try RealityRenderer()
        renderer.cameraSettings.colorBackground = .color(CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        renderer.cameraSettings.antialiasing = .multisample4X
        renderer.entities.append(scene)

        var ortho = OrthographicCameraComponent()
        ortho.near = 0.01
        ortho.far = 40
        ortho.scaleDirection = .vertical
        camera.components.set(ortho)
        scene.addChild(camera)
        renderer.activeCamera = camera

        Lighting.install(in: renderer, scene: scene)
    }

    /// Sets up a layer so RealityRenderer can draw into its drawables with transparency.
    static func configure(_ layer: CAMetalLayer, device: MTLDevice) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm_srgb
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = false
        layer.maximumDrawableCount = 3
    }

    func resize(to size: CGSize) {
        viewSize = size
        updateCamera()
    }

    /// Half the strip width in meters.
    var halfWidthMeters: Float { Float(viewSize.width) / 2 / pointsPerMeter }

    private func updateCamera() {
        guard viewSize.height > 0 else { return }
        let heightMeters = Float(viewSize.height) / pointsPerMeter
        var ortho = camera.components[OrthographicCameraComponent.self] ?? OrthographicCameraComponent()
        ortho.scale = heightMeters * Self.orthoScaleFactor
        camera.components.set(ortho)

        // Aim so the ground line (y = 0, z = 0) sits `groundOffset` points above the bottom edge.
        // For an orthographic camera tilted down by `pitch`, a ground point at z = 0 lands
        // targetY * cos(pitch) below the view center.
        let targetY = (heightMeters / 2 - groundOffset / pointsPerMeter) / cos(pitch)
        let target = SIMD3<Float>(0, targetY, 0)
        let forward = SIMD3<Float>(0, -sin(pitch), -cos(pitch))
        camera.look(at: target, from: target - forward * 10, relativeTo: nil)
    }

    // MARK: World and strip coordinates (strip points, origin at bottom-left)

    func viewPoint(forWorld point: SIMD3<Float>) -> CGPoint {
        let m = camera.transformMatrix(relativeTo: nil)
        let right = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let up = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let origin = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let d = point - origin
        return CGPoint(
            x: CGFloat(dot(d, right) * pointsPerMeter + Float(viewSize.width) / 2),
            y: CGFloat(dot(d, up) * pointsPerMeter + Float(viewSize.height) / 2)
        )
    }

    /// Strip rectangle that covers the entity's visible geometry (its projected bounding box).
    func viewRect(of entity: Entity) -> CGRect? {
        let b = entity.visualBounds(relativeTo: nil)
        guard !b.isEmpty else { return nil }
        var minX = CGFloat.infinity, minY = CGFloat.infinity
        var maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for i in 0..<8 {
            let corner = SIMD3<Float>(
                i & 1 == 0 ? b.min.x : b.max.x,
                i & 2 == 0 ? b.min.y : b.max.y,
                i & 4 == 0 ? b.min.z : b.max.z
            )
            let p = viewPoint(forWorld: corner)
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: Drawing

    /// Plain Metal queue for the `DF_RENDER_MODE=clear` experiment.
    private lazy var clearQueue = device.makeCommandQueue()

    /// Advances RealityKit by `deltaTime` and draws into the layer's next drawable.
    func render(into layer: CAMetalLayer, deltaTime: TimeInterval) {
        guard layer.drawableSize.width >= 1, layer.drawableSize.height >= 1,
              let drawable = layer.nextDrawable() else { return }
        if DebugOptions.env["DF_RENDER_MODE"] == "clear" {
            // Experiment: same layer, same frame loop, no RealityKit. Clears and presents.
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
            guard let buffer = clearQueue?.makeCommandBuffer(),
                  let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
            return
        }
        do {
            let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: drawable.texture))
            let box = UncheckedSendable(drawable)
            try renderer.updateAndRender(deltaTime: deltaTime, cameraOutput: output, onComplete: { _ in
                box.value.present()
            })
        } catch {
            debugLog("render failed: \(error)")
        }
    }

    struct Snapshot {
        let image: CGImage
        /// BGRA, premultiplied, top row first.
        let bytes: [UInt8]
        let width: Int
        let height: Int
    }

    /// Renders off screen (a few warm-up frames, then one more) and reads the pixels back.
    func snapshot(pixelWidth: Int, pixelHeight: Int, frames: Int = 4) async throws -> Snapshot {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: pixelWidth, height: pixelHeight, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw RenderError.noTexture }
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        for _ in 0..<frames {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                do {
                    try renderer.updateAndRender(deltaTime: 1.0 / 30, cameraOutput: output, onComplete: { _ in
                        continuation.resume()
                    })
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        var bytes = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
        texture.getBytes(&bytes, bytesPerRow: pixelWidth * 4,
                         from: MTLRegionMake2D(0, 0, pixelWidth, pixelHeight), mipmapLevel: 0)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(
                width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: pixelWidth * 4, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw RenderError.noImage }
        return Snapshot(image: image, bytes: bytes, width: pixelWidth, height: pixelHeight)
    }

    enum RenderError: Error {
        case noTexture, noImage
    }
}
