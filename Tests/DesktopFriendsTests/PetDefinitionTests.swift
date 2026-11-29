import AppKit
import Foundation
import Testing
@testable import DesktopFriends

/// Checks the data files the app ships: every pet parses, and everything a pet refers to
/// (clips, materials) exists in its model index.
struct PetDefinitionTests {
    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let resources = repo.appending(path: "Resources")

    static func petIDs() throws -> [String] {
        try FileManager.default
            .contentsOfDirectory(atPath: resources.appending(path: "Pets").path)
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }

    @Test func shibaParses() throws {
        let pet = try PetDefinition.load(from: Self.resources.appending(path: "Pets/shiba/pet.json"))
        #expect(pet.id == "shiba")
        #expect(pet.clips["idle"] == "Idle")
        #expect(pet.clips["walk"] == "Walk")
        #expect(pet.bones.tail == ["Tail1", "Tail2", "Tail3"])
        #expect(pet.bones.tailWagAxis.count == 3)
    }

    @Test func everyPetPointsAtRealClipsAndMaterials() throws {
        let ids = try Self.petIDs()
        #expect(!ids.isEmpty)
        for id in ids {
            let pet = try PetDefinition.load(from: Self.resources.appending(path: "Pets/\(id)/pet.json"))
            let index = try ModelIndex.load(from: Self.resources.appending(path: "Models/\(pet.model)/model.json"))
            for (state, clip) in pet.clips {
                #expect(index.clip(named: clip) != nil, "\(id): state \(state) maps to missing clip \(clip)")
            }
            for material in pet.colors.keys {
                #expect(index.materials.contains(material), "\(id): unknown material \(material)")
            }
            for hex in pet.colors.values {
                #expect(NSColor(hex: hex) != nil, "\(id): bad color \(hex)")
            }
        }
    }

    @Test func clipRangesAreOrderedAndInsideTheTimeline() throws {
        let index = try ModelIndex.load(from: Self.resources.appending(path: "Models/quaternius-shiba/model.json"))
        var previousEnd = -1.0
        for clip in index.clips {
            #expect(clip.start > previousEnd, "\(clip.name) overlaps the clip before it")
            #expect(clip.end > clip.start, "\(clip.name) has no length")
            #expect(clip.end <= index.timelineDuration + 0.001, "\(clip.name) ends after the timeline")
            previousEnd = clip.end
        }
    }

    @Test func missingFieldsFailToDecode() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PetDefinition.self, from: Data(#"{"id": "x"}"#.utf8))
        }
    }

    @Test(arguments: ["#FF8000", "ff8000", "#2B2421"])
    func validHexColors(_ hex: String) {
        #expect(NSColor(hex: hex) != nil)
    }

    @Test(arguments: ["", "#FFF", "#GG0000", "#12345678"])
    func invalidHexColors(_ hex: String) {
        #expect(NSColor(hex: hex) == nil)
    }
}
