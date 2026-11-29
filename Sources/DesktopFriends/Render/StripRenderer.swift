import AppKit
import Metal
import QuartzCore
import simd

/// Draws one strip's pets with a small Metal renderer: GPU skinning, soft lighting, 4x MSAA in
/// memoryless targets (no memory cost on Apple silicon), a blob shadow, and a transparent
/// background. Replaced RealityKit in M0 (see CLAUDE.md for the measurements).
///
/// World layout: meters, y up, ground plane at y = 0, pets walk along x near z = 0.
/// The camera is orthographic, so a pet looks the same anywhere on a very wide strip.
@MainActor
final class StripRenderer {
    static let colorFormat: MTLPixelFormat = .bgra8Unorm_srgb
    static let depthFormat: MTLPixelFormat = .depth32Float
    static let sampleCount = 4

    let device: MTLDevice
    var pets: [Pet] = []

    /// Screen points per world meter. Sets how big the pets look.
    var pointsPerMeter: Float = 230 { didSet { updateCamera() } }
    /// Points between the strip's bottom edge and the ground line where paws touch. Front paws
    /// dip about 10 pt below the line when a pet turns to face you, so keep this margin
    /// (M1 moves the panel down into the margin instead, so paws touch the Dock).
    var groundOffset: Float = 12 { didSet { updateCamera() } }
    /// Downward camera tilt in radians. A little tilt shows the pets' backs and reads as 3D.
    var pitch: Float = DebugOptions.pitchDegrees * .pi / 180 { didSet { updateCamera() } }

    private(set) var viewSize: CGSize = .zero
    private let queue: MTLCommandQueue
    private let petPipeline: MTLRenderPipelineState
    private let shadowPipeline: MTLRenderPipelineState
    private let petDepth: MTLDepthStencilState
    private let shadowDepth: MTLDepthStencilState
    private var msaaColor: MTLTexture?
    private var msaaDepth: MTLTexture?

    private var cameraRight = SIMD3<Float>(1, 0, 0)
    private var cameraUp = SIMD3<Float>(0, 1, 0)
    private var cameraForward = SIMD3<Float>(0, 0, -1)
    private var cameraPosition = SIMD3<Float>(0, 0, 10)
    private var viewProjection = matrix_identity_float4x4

    enum RenderError: Error {
        case setup(String)
    }

    init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw RenderError.setup("command queue") }
        self.queue = queue
        let library = try device.makeLibrary(source: Shaders.source, options: nil)

        let vertices = MTLVertexDescriptor()
        let attributes: [(MTLVertexFormat, Int)] = [(.float3, 0), (.float3, 12), (.float4, 24), (.ushort4, 40), (.ushort, 48)]
        for (i, (format, offset)) in attributes.enumerated() {
            vertices.attributes[i].format = format
            vertices.attributes[i].offset = offset
            vertices.attributes[i].bufferIndex = 0
        }
        vertices.layouts[0].stride = ModelData.vertexStride

        let pet = MTLRenderPipelineDescriptor()
        pet.label = "pet"
        pet.vertexFunction = library.makeFunction(name: "pet_vertex")
        pet.fragmentFunction = library.makeFunction(name: "pet_fragment")
        pet.vertexDescriptor = vertices
        pet.rasterSampleCount = Self.sampleCount
        pet.colorAttachments[0].pixelFormat = Self.colorFormat
        pet.depthAttachmentPixelFormat = Self.depthFormat
        petPipeline = try device.makeRenderPipelineState(descriptor: pet)

        let shadow = MTLRenderPipelineDescriptor()
        shadow.label = "shadow"
        shadow.vertexFunction = library.makeFunction(name: "shadow_vertex")
        shadow.fragmentFunction = library.makeFunction(name: "shadow_fragment")
        shadow.rasterSampleCount = Self.sampleCount
        shadow.depthAttachmentPixelFormat = Self.depthFormat
        let blend = shadow.colorAttachments[0]!
        blend.pixelFormat = Self.colorFormat
        blend.isBlendingEnabled = true
        blend.sourceRGBBlendFactor = .one
        blend.sourceAlphaBlendFactor = .one
        blend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        blend.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        shadowPipeline = try device.makeRenderPipelineState(descriptor: shadow)

        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .less
        depth.isDepthWriteEnabled = true
        let noDepth = MTLDepthStencilDescriptor()
        noDepth.depthCompareFunction = .always
        noDepth.isDepthWriteEnabled = false
        guard let petDepth = device.makeDepthStencilState(descriptor: depth),
              let shadowDepth = device.makeDepthStencilState(descriptor: noDepth)
        else { throw RenderError.setup("depth states") }
        self.petDepth = petDepth
        self.shadowDepth = shadowDepth
    }

    /// Sets up a layer for transparent drawing.
    static func configure(_ layer: CAMetalLayer, device: MTLDevice) {
        layer.device = device
        layer.pixelFormat = colorFormat
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
    }

    func resize(to size: CGSize) {
        viewSize = size
        updateCamera()
    }

    /// Half the strip width in meters.
    var halfWidthMeters: Float { Float(viewSize.width) / 2 / pointsPerMeter }

    private func updateCamera() {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        let halfWidth = Float(viewSize.width) / 2 / pointsPerMeter
        let halfHeight = Float(viewSize.height) / 2 / pointsPerMeter
        // Aim so the ground line (y = 0, z = 0) sits `groundOffset` points above the bottom edge.
        // With an orthographic camera tilted down by `pitch`, a ground point at z = 0 lands
        // targetY * cos(pitch) below the view center.
        let targetY = (halfHeight - groundOffset / pointsPerMeter) / cos(pitch)
        cameraForward = SIMD3(0, -sin(pitch), -cos(pitch))
        cameraUp = SIMD3(0, cos(pitch), -sin(pitch))
        cameraRight = SIMD3(1, 0, 0)
        cameraPosition = SIMD3(0, targetY, 0) - cameraForward * 10

        let back = -cameraForward
        let view = simd_float4x4(rows: [
            SIMD4(cameraRight, -dot(cameraRight, cameraPosition)),
            SIMD4(cameraUp, -dot(cameraUp, cameraPosition)),
            SIMD4(back, -dot(back, cameraPosition)),
            SIMD4(0, 0, 0, 1),
        ])
        let near: Float = 0.1, far: Float = 30
        let projection = simd_float4x4(rows: [
            SIMD4(1 / halfWidth, 0, 0, 0),
            SIMD4(0, 1 / halfHeight, 0, 0),
            SIMD4(0, 0, -1 / (far - near), -near / (far - near)),
            SIMD4(0, 0, 0, 1),
        ])
        viewProjection = projection * view
    }

    // MARK: World and strip coordinates (strip points, origin at bottom-left)

    func viewPoint(forWorld point: SIMD3<Float>) -> CGPoint {
        let d = point - cameraPosition
        return CGPoint(
            x: CGFloat(dot(d, cameraRight) * pointsPerMeter + Float(viewSize.width) / 2),
            y: CGFloat(dot(d, cameraUp) * pointsPerMeter + Float(viewSize.height) / 2)
        )
    }

    /// The world point under a strip point, `depth` meters toward the viewer.
    func worldPoint(forView p: CGPoint, depth: Float) -> SIMD3<Float> {
        let u = (Float(p.x) - Float(viewSize.width) / 2) / pointsPerMeter
        let v = (Float(p.y) - Float(viewSize.height) / 2) / pointsPerMeter
        let onPlane = cameraPosition + cameraRight * u + cameraUp * v
        return onPlane + cameraForward * ((depth - onPlane.z) / cameraForward.z)
    }

    /// Strip rectangle around the pet: its skinning joints, padded for the body around them.
    /// The padding was checked against rendered pixels in M0 (the snout reaches about 17 pt
    /// past the head joint). M2 replaces this with a tighter shape.
    func viewRect(of pet: Pet) -> CGRect? {
        let points = pet.skinningJointPositions().map(viewPoint(forWorld:))
        guard let first = points.first else { return nil }
        var rect = CGRect(origin: first, size: .zero)
        for p in points.dropFirst() { rect = rect.union(CGRect(origin: p, size: .zero)) }
        return rect.insetBy(dx: -20, dy: -10)
    }

    // MARK: Drawing

    /// Draws the pets as they are now into the layer's next drawable.
    func render(into layer: CAMetalLayer) {
        guard layer.drawableSize.width >= 1, layer.drawableSize.height >= 1,
              let drawable = layer.nextDrawable(),
              let buffer = queue.makeCommandBuffer()
        else { return }
        encode(into: drawable.texture, buffer: buffer)
        buffer.present(drawable)
        buffer.commit()
    }

    private func encode(into target: MTLTexture, buffer: MTLCommandBuffer) {
        guard let (color, depth) = renderTargets(width: target.width, height: target.height) else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }

        encoder.setRenderPipelineState(shadowPipeline)
        encoder.setDepthStencilState(shadowDepth)
        for pet in pets {
            let center = pet.position * SIMD3(1, 0, 1)
                + simd_quatf(angle: pet.yaw, axis: [0, 1, 0]).act(pet.shadowCenter)
            // Fade the shadow a little while the pet is in the air.
            let opacity = 0.28 * max(0.4, 1 - pet.position.y * 2.5)
            var shadow = ShadowUniforms(
                viewProjection: viewProjection,
                center: SIMD4(center.x, 0.001, center.z, 0),
                size: SIMD4(pet.shadowHalfSize.x, pet.shadowHalfSize.y, opacity, 0),
                axis: SIMD4(cos(pet.yaw), sin(pet.yaw), 0, 0))
            encoder.setVertexBytes(&shadow, length: MemoryLayout<ShadowUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&shadow, length: MemoryLayout<ShadowUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        encoder.setRenderPipelineState(petPipeline)
        encoder.setDepthStencilState(petDepth)
        var frame = FrameUniforms(
            viewProjection: viewProjection,
            lightDirection: SIMD4(simd_normalize(SIMD3<Float>(-0.45, 0.85, 0.55)), 0),
            keyColor: SIMD4(0.85, 0.82, 0.77, 0),
            skyColor: SIMD4(0.42, 0.45, 0.52, 0),
            groundColor: SIMD4(0.17, 0.15, 0.14, 0),
            rim: SIMD4(0.16, 0.16, 0.18, 3),
            cameraForward: SIMD4(cameraForward, 0),
            specular: SIMD4(0.06, 28, 0, 0))
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        for pet in pets {
            var model = pet.modelMatrix
            encoder.setVertexBuffer(pet.asset.vertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&model, length: MemoryLayout<simd_float4x4>.stride, index: 2)
            pet.palette.withUnsafeBytes { raw in
                if let base = raw.baseAddress { encoder.setVertexBytes(base, length: raw.count, index: 3) }
            }
            pet.materialColors.withUnsafeBytes { raw in
                if let base = raw.baseAddress { encoder.setVertexBytes(base, length: raw.count, index: 4) }
            }
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: pet.asset.indexCount, indexType: .uint32,
                indexBuffer: pet.asset.indexBuffer, indexBufferOffset: 0)
        }
        encoder.endEncoding()
    }

    /// 4x MSAA color and depth targets. Memoryless: they live only in tile memory on the GPU.
    private func renderTargets(width: Int, height: Int) -> (MTLTexture, MTLTexture)? {
        if let color = msaaColor, let depth = msaaDepth, color.width == width, color.height == height {
            return (color, depth)
        }
        func target(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor()
            d.textureType = .type2DMultisample
            d.sampleCount = Self.sampleCount
            d.pixelFormat = format
            d.width = width
            d.height = height
            d.usage = .renderTarget
            d.storageMode = .memoryless
            return device.makeTexture(descriptor: d)
        }
        msaaColor = target(Self.colorFormat)
        msaaDepth = target(Self.depthFormat)
        guard let color = msaaColor, let depth = msaaDepth else { return nil }
        return (color, depth)
    }

    struct Snapshot {
        let image: CGImage
        /// BGRA, premultiplied, top row first.
        let bytes: [UInt8]
        let width: Int
        let height: Int
    }

    /// Renders off screen and reads the pixels back (tests and the snapshot tool).
    func snapshot(pixelWidth: Int, pixelHeight: Int) throws -> Snapshot {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.colorFormat, width: pixelWidth, height: pixelHeight, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor),
              let buffer = queue.makeCommandBuffer()
        else { throw RenderError.setup("snapshot texture") }
        encode(into: texture, buffer: buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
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
        else { throw RenderError.setup("snapshot image") }
        return Snapshot(image: image, bytes: bytes, width: pixelWidth, height: pixelHeight)
    }

    /// Waits until the GPU has finished all submitted work (benchmarks).
    func finishGPUWork() {
        let buffer = queue.makeCommandBuffer()
        buffer?.commit()
        buffer?.waitUntilCompleted()
    }

    /// Encodes and submits one frame into an offscreen texture (benchmarks).
    func renderOffscreen(into texture: MTLTexture, wait: Bool) {
        guard let buffer = queue.makeCommandBuffer() else { return }
        encode(into: texture, buffer: buffer)
        buffer.commit()
        if wait { buffer.waitUntilCompleted() }
    }
}

/// Matches `FrameUniforms` in Shaders.swift.
struct FrameUniforms {
    var viewProjection: simd_float4x4
    var lightDirection: SIMD4<Float>
    var keyColor: SIMD4<Float>
    var skyColor: SIMD4<Float>
    var groundColor: SIMD4<Float>
    var rim: SIMD4<Float>
    var cameraForward: SIMD4<Float>
    var specular: SIMD4<Float>
}

/// Matches `ShadowUniforms` in Shaders.swift.
struct ShadowUniforms {
    var viewProjection: simd_float4x4
    var center: SIMD4<Float>
    var size: SIMD4<Float>
    var axis: SIMD4<Float>
}
