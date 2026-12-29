import Foundation
import Testing
@testable import DesktopFriends

/// Checks the data files the app ships: every pet parses, and everything a pet refers to
/// (model, clips, materials, joints) exists.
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

    @Test func petsThatGroomHaveTheMove() throws {
        for id in try Self.petIDs() {
            let pet = try PetDefinition.load(from: Self.resources.appending(path: "Pets/\(id)/pet.json"))
            if pet.personality.grooming > 0 { #expect(pet.states["groom"] != nil, "\(id)") }
        }
    }

    /// The Golden still uses the old model with procedural poses.
    @Test func goldenUsesProceduralPoses() throws {
        let pet = try PetDefinition.load(from: Self.resources.appending(path: "Pets/golden/pet.json"))
        #expect(pet.states["sit"]?.pose == "sit")
        #expect(pet.poses["sit"] != nil)
        #expect(pet.bones.tail == ["Tail1", "Tail2", "Tail3"])
    }

    @Test func shibaParses() throws {
        let pet = try PetDefinition.load(from: Self.resources.appending(path: "Pets/shiba/pet.json"))
        #expect(pet.id == "shiba")
        #expect(pet.states["idle"]?.clip == "Idle")
        #expect(pet.states["walk"]?.clip == "Walk")
        #expect(pet.states["sit"]?.intro == "SitDown")
        #expect(pet.states["idle"]?.introAfter?["sit"] == "SitUp")
        #expect(pet.bones.tail == ["Tail"])
        #expect(pet.bones.tailWagAxis.count == 3)
    }

    @Test func everyPetPointsAtRealClipsMaterialsAndJoints() throws {
        let ids = try Self.petIDs()
        #expect(!ids.isEmpty)
        for id in ids {
            let pet = try PetDefinition.load(from: Self.resources.appending(path: "Pets/\(id)/pet.json"))
            let index = try ModelIndex.load(from: Self.resources.appending(path: "Models/\(pet.model)/model.json"))
            for (state, look) in pet.states {
                #expect(index.clip(named: look.clip) != nil, "\(id): state \(state) uses missing clip \(look.clip)")
                if let pose = look.pose {
                    #expect(pet.poses[pose] != nil, "\(id): state \(state) uses missing pose \(pose)")
                }
            }
            for (name, recipe) in pet.poses {
                for turn in recipe.turns {
                    #expect(index.joint(named: turn.joint) != nil, "\(id): pose \(name) turns unknown joint \(turn.joint)")
                }
            }
            for pair in pet.bones.feet ?? [] {
                #expect(pair.count == 2 && pair.allSatisfy { index.joint(named: $0) != nil }, "\(id): bad feet entry \(pair)")
            }
            for state in DogBehaviorTests.animationsUsedByBehavior {
                #expect(pet.states[state] != nil, "\(id): behavior needs a look for \(state)")
            }
            for (material, hex) in pet.colors {
                #expect(index.materialIndex(named: material) != nil, "\(id): unknown material \(material)")
                #expect(linearColor(hex: hex) != nil, "\(id): bad color \(hex)")
            }
            for joint in pet.bones.tail + (pet.bones.neck ?? []) + [pet.bones.head].compactMap({ $0 }) {
                #expect(index.joint(named: joint) != nil, "\(id): unknown joint \(joint)")
            }
        }
    }

    @Test func missingFieldsFailToDecode() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PetDefinition.self, from: Data(#"{"id": "x"}"#.utf8))
        }
    }

    @Test(arguments: ["#FF8000", "ff8000", "#2B2421"])
    func validHexColors(_ hex: String) {
        #expect(linearColor(hex: hex) != nil)
    }

    @Test(arguments: ["", "#FFF", "#GG0000", "#12345678", "#-12345"])
    func invalidHexColors(_ hex: String) {
        #expect(linearColor(hex: hex) == nil)
    }

    @Test func hexColorsBecomeLinear() throws {
        let white = try #require(linearColor(hex: "#FFFFFF"))
        let mid = try #require(linearColor(hex: "#808080"))
        #expect(white == SIMD4(1, 1, 1, 1))
        // sRGB 128 is about 0.216 in linear light.
        #expect(abs(mid.x - 0.216) < 0.002)
    }
}
