import AppKit
import Testing
@testable import DesktopFriends

/// Where strips go on screens, and which displays continue each other.
struct OverlayGeometryTests {
    // Laptop alone, Dock at the bottom (70 pt tall), menu bar 25 pt.
    static let laptop = NSRect(x: 0, y: 0, width: 1512, height: 982)
    static let laptopVisible = NSRect(x: 0, y: 70, width: 1512, height: 887)

    @Test func stripSitsOnTopOfTheDockAndReachesIntoIt() {
        let g = OverlayController.geometry(screenFrame: Self.laptop, visibleFrame: Self.laptopVisible, ground: .dockTop)
        #expect(g.groundOffset == OverlayController.groundMargin)
        #expect(g.frame.minY == 70 - OverlayController.groundMargin)
        #expect(g.frame.minY + g.groundOffset == 70)  // ground line = top of the Dock
        #expect(g.frame.width == 1512)
        #expect(g.frame.height == OverlayController.stripHeight + OverlayController.groundMargin)
    }

    @Test func screenEdgeModeUsesTheBottomOfTheScreen() {
        let g = OverlayController.geometry(screenFrame: Self.laptop, visibleFrame: Self.laptopVisible, ground: .screenEdge)
        #expect(g.frame.minY == 0)
        #expect(g.groundOffset == 0)  // cannot reach below the screen
        #expect(g.frame.width == 1512)
    }

    @Test func dockOnTheLeftNarrowsTheStrip() {
        let visible = NSRect(x: 64, y: 0, width: 1448, height: 957)
        let g = OverlayController.geometry(screenFrame: Self.laptop, visibleFrame: visible, ground: .dockTop)
        #expect(g.frame.minX == 64)
        #expect(g.frame.width == 1448)
        #expect(g.frame.minY == 0)  // no Dock below, so the strip starts at the screen bottom
    }

    @Test func ultrawideToTheRightIsANeighbor() {
        let ultrawide = NSRect(x: 1512, y: -200, width: 5120, height: 1440)
        let frames = [Self.laptop, ultrawide]
        #expect(OverlayController.neighbor(of: Self.laptop, among: frames, towardRight: true) == 1)
        #expect(OverlayController.neighbor(of: Self.laptop, among: frames, towardRight: false) == nil)
        #expect(OverlayController.neighbor(of: ultrawide, among: frames, towardRight: false) == 0)
    }

    @Test func aDogKeepsItsDesktopSpotWhenItChangesDisplay() {
        let laptopStrip = NSRect(x: 0, y: 58, width: 1512, height: 212)
        let ultrawideStrip = NSRect(x: 1512, y: -142, width: 5120, height: 212)
        let ppm: Float = 230
        let rightEdge = Float(1512) / 2 / ppm  // laptop strip's right end
        let onUltrawide = OverlayController.transferX(rightEdge, from: laptopStrip, to: ultrawideStrip, pointsPerMeter: ppm, toPointsPerMeter: ppm)
        #expect(abs(onUltrawide - (-Float(5120) / 2 / ppm)) < 0.001)  // the ultrawide's left end
        let back = OverlayController.transferX(onUltrawide, from: ultrawideStrip, to: laptopStrip, pointsPerMeter: ppm, toPointsPerMeter: ppm)
        #expect(abs(back - rightEdge) < 0.001)
    }

    @Test func spotStaysPutBetweenScreensWithDifferentSizes() {
        let small = NSRect(x: 0, y: 0, width: 1000, height: 200), big = NSRect(x: 1000, y: 0, width: 3000, height: 200)
        let x = OverlayController.transferX(500 / 150, from: small, to: big, pointsPerMeter: 150, toPointsPerMeter: 230)
        #expect(abs(x - (-1500 / 230)) < 0.001)  // the big screen's left end
    }

    @Test func eachScreenHasItsOwnSize() throws {
        var s = AppSettings()
        s.screenSizes["Laptop"] = 0.7
        s.screenSizes["Huge"] = 9
        #expect(s.size(onScreen: "Laptop") == 0.7)
        #expect(s.size(onScreen: "Monitor") == 1)
        #expect(s.size(onScreen: "Huge") == AppSettings.sizeRange.upperBound)
        let again = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(again == s)
        #expect(again.walksBetweenScreens)
    }

    @Test func stackedDisplaysAreNotNeighbors() {
        let above = NSRect(x: 0, y: 982, width: 5120, height: 1440)
        #expect(OverlayController.neighbor(of: Self.laptop, among: [Self.laptop, above], towardRight: true) == nil)
        #expect(OverlayController.neighbor(of: Self.laptop, among: [Self.laptop, above], towardRight: false) == nil)
    }

    @Test func dogsWalkBetweenStackedDisplaysAsIfSideBySide() {
        let above = NSRect(x: -1744, y: 982, width: 5120, height: 1440)
        let frames = [Self.laptop, above]
        for right in [true, false] {
            #expect(OverlayController.stackedNeighbor(of: Self.laptop, among: frames, towardRight: right) == 1)
            #expect(OverlayController.stackedNeighbor(of: above, among: frames, towardRight: right) == 0)
        }
        // Two displays above: going right enters the left one, going left the right one.
        let a = NSRect(x: -1000, y: 982, width: 1500, height: 900), b = NSRect(x: 500, y: 982, width: 1500, height: 900)
        #expect(OverlayController.stackedNeighbor(of: Self.laptop, among: [Self.laptop, a, b], towardRight: true) == 1)
        #expect(OverlayController.stackedNeighbor(of: Self.laptop, among: [Self.laptop, a, b], towardRight: false) == 2)
        // Side by side displays do not count as stacked.
        let beside = NSRect(x: 1512, y: 0, width: 1512, height: 982)
        #expect(OverlayController.stackedNeighbor(of: Self.laptop, among: [Self.laptop, beside], towardRight: true) == nil)
    }

    @Test func aHeldDogGoesToTheDisplayUnderTheCursor() {
        let above = NSRect(x: -1800, y: 982, width: 5120, height: 1440)
        let frames = [Self.laptop, above]
        #expect(OverlayController.screenIndex(at: NSPoint(x: 700, y: 500), among: frames) == 0)
        #expect(OverlayController.screenIndex(at: NSPoint(x: 700, y: 1100), among: frames) == 1)
        #expect(OverlayController.screenIndex(at: NSPoint(x: 700, y: 990), among: frames) == 1)
        #expect(OverlayController.screenIndex(at: NSPoint(x: -300, y: 500), among: frames) == nil)  // beside the laptop
    }

    @MainActor
    @Test func settingsRoundTripAndOldFilesLoad() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "df-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "settings.json")
        let store = SettingsStore(fileURL: file)
        #expect(store.settings.ground == .dockTop)
        store.update { $0.ground = .screenEdge }
        #expect(SettingsStore(fileURL: file).settings.ground == .screenEdge)
        try Data("{}".utf8).write(to: file)
        #expect(SettingsStore(fileURL: file).settings.ground == .dockTop)
    }
}
