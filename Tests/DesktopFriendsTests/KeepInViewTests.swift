import Foundation
import Metal
import Testing
@testable import DesktopFriends

/// No dog may lose its paws at the bottom edge of the strip.
@MainActor
struct KeepInViewTests {
    /// Plays a state until it settles, keeping the dog in view like the app does.
    private func settle(_ id: String, _ state: String, yaw: Float, groundOffset: Float, size: Float = 1) throws -> (pet: Pet, lowest: Float)? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let resources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Resources")
        let pet = try Pet.load(id: id, resources: resources, device: device)
        let renderer = try StripRenderer(device: device)
        renderer.pointsPerMeter = 230 * size
        renderer.groundOffset = groundOffset
        renderer.resize(to: CGSize(width: 600, height: 200 + CGFloat(groundOffset)))
        let player = PosePlayer(pet: pet)
        player.play(state: state, fade: 0)
        pet.yaw = yaw
        for _ in 0..<90 {
            player.advance(1.0 / 30)
            player.apply()
            renderer.keepInView(pet, dt: 1.0 / 30)
        }
        return (pet, renderer.lowestPoint(of: pet))
    }

    @Test(arguments: [("corgi", "sploot", Float(1.21)), ("corgi", "wiggle", 1.05), ("golden", "lie", -1.51),
                      ("golden", "smile", -1.51), ("shiba", "sleep", -0.6), ("shiba", "lie", 1.4)])
    func pawsStayOnScreen(id: String, state: String, yaw: Float) throws {
        for groundOffset: Float in [0, 12] {  // without and with a Dock below
            for size: Float in [1, 1.5] {
                guard let result = try settle(id, state, yaw: yaw, groundOffset: groundOffset, size: size) else { return }
                #expect(result.lowest > 0, "\(id) \(state) ground \(groundOffset) size \(size): \(result.lowest) pt")
            }
        }
    }

    @Test func walkingSideOnAboveTheDockStaysInPlace() throws {
        guard let result = try settle("golden", "walk", yaw: 0, groundOffset: 12) else { return }
        #expect(result.pet.position.z == 0, "\(result.pet.position.z * 230 * 0.208) pt")
    }
}
