import Foundation
import JigsawCore
import XCTest

final class JigsawResourceReferenceTests: XCTestCase {
    func testPreparedAssemblyAliasesResolveAndOtherLayoutsSurviveExport() throws {
        let original = try JigsawExample.preparedProject(id: "minecraft:main")
        let assembly = try XCTUnwrap(original.assembly)
        var other = assembly
        other.seed = 42
        var resources = try original.resources()
        resources["structura-assembly.json"] = try JSONEncoder().encode([
            "main": assembly, "other": other, "example:other": assembly,
        ])
        let imported = try JigsawPackImport.pack(resources: resources, structure: "main")
        XCTAssertEqual(imported.id, "minecraft:main")
        XCTAssertEqual(imported.assembly, assembly)
        let exported = try imported.resources()
        let layouts = try JSONDecoder().decode([String: JigsawAssembly].self, from: XCTUnwrap(exported["structura-assembly.json"]))
        XCTAssertEqual(layouts, ["minecraft:main": assembly, "minecraft:other": other, "example:other": assembly])
        let reopened = try JigsawPackImport.pack(resources: exported, structure: "minecraft:main")
        XCTAssertEqual(reopened.assembly, assembly)
        XCTAssertEqual(reopened.parts.map(\.template), original.parts.map(\.template))
    }

    func testAmbiguousAssemblyAliasesAreRejectedOnImportAndExport() throws {
        var project = try JigsawExample.preparedProject(id: "minecraft:main")
        let assembly = try XCTUnwrap(project.assembly)
        var conflicting = assembly
        conflicting.seed = 42
        let data = try JSONEncoder().encode(["main": assembly, "minecraft:main": conflicting])
        var resources = try project.resources()
        resources["structura-assembly.json"] = data
        XCTAssertThrowsError(try JigsawPackImport.pack(resources: resources, structure: "main")) {
            XCTAssertTrue($0.localizedDescription.contains("Duplicate canonical structure IDs"))
        }
        project.extraResources["structura-assembly.json"] = data
        XCTAssertThrowsError(try project.resources()) {
            XCTAssertTrue($0.localizedDescription.contains("Duplicate canonical structure IDs"))
        }
        XCTAssertEqual(project.assembly, assembly)
        XCTAssertEqual(project.extraResources["structura-assembly.json"], data)
    }

    func testShortStructureReferenceRetainsPlacementAndForeignJSON() throws {
        let original = try JigsawExample.project(id: "minecraft:main")
        var resources = try original.resources()
        let path = "data/minecraft/worldgen/structure_set/main.json"
        var fields = try XCTUnwrap(JSONDecoder().decode(JigsawJSON.self, from: XCTUnwrap(resources[path])).fields)
        let foreign = JigsawJSON.number(Decimal(string: "9007199254740993")!)
        let entries = JigsawJSON.array([
            .object(["structure": .string("main"), "weight": .integer(3), "example:extra": foreign]),
            .object(["structure": .string("example:other"), "weight": .integer(2)]),
        ])
        fields["structures"] = entries
        fields["example:extra"] = foreign
        var placement = try XCTUnwrap(fields["placement"]?.fields)
        placement["spacing"] = .integer(23)
        placement["separation"] = .integer(7)
        placement["salt"] = .integer(91)
        placement["example:extra"] = foreign
        fields["placement"] = .object(placement)
        resources[path] = try JigsawJSON.object(fields).data()
        let imported = try JigsawPackImport.pack(resources: resources, structure: "minecraft:main")
        XCTAssertEqual(imported.generation.naturalPlacement, true)
        XCTAssertEqual(imported.generation.spacing, 23)
        XCTAssertEqual(imported.generation.separation, 7)
        XCTAssertEqual(imported.generation.salt, 91)
        XCTAssertEqual(imported.generation.structureSetExtras?["structures"], entries)
        XCTAssertNil(imported.extraResources[path])
        let exported = try imported.resources()
        XCTAssertEqual(try JSONDecoder().decode(JigsawJSON.self, from: XCTUnwrap(exported[path])), .object(fields))
        XCTAssertEqual(try JigsawPackImport.pack(resources: exported, structure: "main").generation, imported.generation)
    }

    func testShortReferencesStillRejectMultipleSetsAndUnsupportedSetNames() throws {
        let original = try JigsawExample.project(id: "minecraft:main")
        var resources = try original.resources()
        let path = "data/minecraft/worldgen/structure_set/main.json"
        var fields = try XCTUnwrap(JSONDecoder().decode(JigsawJSON.self, from: XCTUnwrap(resources[path])).fields)
        fields["structures"] = .array([.object(["structure": .string("main"), "weight": .integer(1)])])
        let alias = try JigsawJSON.object(fields).data()
        let other = "data/minecraft/worldgen/structure_set/other.json"
        resources[other] = alias
        XCTAssertThrowsError(try JigsawPackImport.pack(resources: resources, structure: "main")) {
            XCTAssertTrue($0.localizedDescription.contains("multiple structure sets"))
        }
        resources[path] = nil
        XCTAssertThrowsError(try JigsawPackImport.pack(resources: resources, structure: "main")) {
            XCTAssertTrue($0.localizedDescription.contains("structure set to use the structure ID"))
        }
    }

    func testShortReferencesUseMinecraftInsteadOfTheSelectedProjectsNamespace() throws {
        let original = try JigsawExample.preparedProject(id: "example:main")
        let assembly = try XCTUnwrap(original.assembly)
        var resources = try original.resources()
        resources["structura-assembly.json"] = try JSONEncoder().encode(["main": assembly])
        let path = "data/example/worldgen/structure_set/main.json"
        var fields = try XCTUnwrap(JSONDecoder().decode(JigsawJSON.self, from: XCTUnwrap(resources[path])).fields)
        fields["structures"] = .array([.object(["structure": .string("main"), "weight": .integer(1)])])
        let bytes = try JigsawJSON.object(fields).data()
        resources[path] = bytes
        let imported = try JigsawPackImport.pack(resources: resources, structure: "example:main")
        XCTAssertNil(imported.assembly)
        XCTAssertEqual(imported.generation.naturalPlacement, false)
        XCTAssertEqual(imported.extraResources[path], bytes)
        let exported = try imported.resources()
        XCTAssertEqual(exported[path], bytes)
        let layouts = try JSONDecoder().decode([String: JigsawAssembly].self, from: XCTUnwrap(exported["structura-assembly.json"]))
        XCTAssertEqual(layouts, ["minecraft:main": assembly])
    }
}
