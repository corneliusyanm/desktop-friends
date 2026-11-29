import CoreGraphics
import RealityKit

/// Soft studio lighting: a small procedural sky for image based light, plus one key light.
/// Generated at launch, so no lighting asset files are needed.
@MainActor
enum Lighting {
    static func install(in renderer: RealityRenderer, scene: Entity) {
        do {
            renderer.lighting.resource = try makeEnvironment()
            renderer.lighting.intensityExponent = 0
        } catch {
            debugLog("environment light failed: \(error)")
        }
        let key = DirectionalLight()
        key.light.intensity = 2000
        key.look(at: .zero, from: SIMD3<Float>(-1.2, 2.6, 2.2), relativeTo: nil)
        scene.addChild(key)
    }

    /// 64 x 32 equirectangular gradient: warm white above, neutral at the horizon, darker below.
    static func makeEnvironment() throws -> EnvironmentResource {
        let width = 64, height = 32
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let gradient = CGGradient(
                colorsSpace: space,
                colors: [
                    CGColor(srgbRed: 1.00, green: 0.98, blue: 0.95, alpha: 1),
                    CGColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1),
                    CGColor(srgbRed: 0.50, green: 0.48, blue: 0.46, alpha: 1),
                ] as CFArray,
                locations: [0, 0.5, 1])
        else { throw LightingError.cannotDraw }
        // CGContext has its origin at the bottom, so the sky is drawn at y = height.
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: height), end: .zero, options: [])
        guard let image = context.makeImage() else { throw LightingError.cannotDraw }
        return try EnvironmentResource(equirectangular: image, withName: "soft-studio")
    }

    enum LightingError: Error {
        case cannotDraw
    }
}
