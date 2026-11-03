import Document
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class EntityCreationTests: XCTestCase {
    func testNewLivingTemplatesHaveNativeHealthWhileExistingAndCustomDataStayExplicit() throws {
        for (id, health): (String, Float) in [("blaze", 20), ("spider", 16), ("cave_spider", 12), ("cow", 10), ("salmon", 3), ("slime", 1), ("magma_cube", 1)] {
            let template = try IndividualTemplate.create(kind: .entity, identifier: "minecraft:" + id, dataVersion: 3955).clipboard()
            XCTAssertEqual(template.entities?.first?["Health"], .float(health), id)
        }
        for id in ["minecraft:item_frame", "minecraft:block_display", "mod:blaze"] {
            XCTAssertNil(try EntityCreation(identifier: id).build(at: .zero, dataVersion: 3955)["Health"], id)
        }
        XCTAssertNil(try EntityCreation(identifier: "minecraft:blaze").build(at: .zero, dataVersion: 4325)["Health"])
        let custom = try EntityCreation(identifier: "minecraft:blaze", nbt: "{Health:7.5f,Foreign:99L}").build(at: .zero, dataVersion: 3955)
        XCTAssertEqual(custom["Health"], .float(7.5))
        XCTAssertEqual(custom["Foreign"], .long(99))
        let explicit = try EntityCreation(identifier: "minecraft:blaze", nbt: "{Foreign:99L}").build(at: .zero, dataVersion: 3955)
        XCTAssertNil(explicit["Health"])
    }

    func testTranslationKeysAreRejectedDuringCreationWithoutRenamingExistingData() throws {
        for (key, actual) in [("minecraft:falling_block_type", "minecraft:falling_block"), ("minecraft:killer_bunny", "minecraft:rabbit")] {
            XCTAssertThrowsError(try IndividualTemplate.create(kind: .entity, identifier: key, dataVersion: 3955)) { error in
                XCTAssertTrue(error.localizedDescription.contains(actual))
                XCTAssertTrue(error.localizedDescription.contains("translation key"))
            }
            let existing: NBT = .compound(["id": .string(key), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Foreign": .long(9)])
            XCTAssertEqual(try WorldEntity.read(.list(type: 10, [existing])).first?.data, existing)
        }
        let sand = try IndividualTemplate.create(kind: .entity, identifier: "minecraft:falling_block", dataVersion: 3955).clipboard()
        XCTAssertEqual(sand.entities?.first?["BlockState"]?["Name"], .string("minecraft:sand"))
        XCTAssertNoThrow(try IndividualTemplate.create(kind: .entity, identifier: "mod:falling_block_type", dataVersion: 3955))
    }

    func testNewCreatureTemplatesEnableTheExistingDespawnPropertyAndExplicitFalseWins() throws {
        for version in [3700, 3837, 3955] {
            for id in ["minecraft:zombie", "minecraft:cow", "minecraft:wolf"] {
                let template = try IndividualTemplate.create(kind: .entity, identifier: id, dataVersion: version)
                let node = try XCTUnwrap(template.clipboard().entities?.first)
                XCTAssertEqual(node["PersistenceRequired"], .byte(1))
                let property = try XCTUnwrap(
                    NBTProperties.read(
                        .compound(["Entities": .list(type: 10, [node])]),
                        entities: true, dataVersion: version
                    ).first { $0.title == "Prevent despawning" })
                XCTAssertEqual(property.control, .toggle)
                XCTAssertEqual(property.text, "1")
                let chosen = try EntityCreation(identifier: id, nbt: "{PersistenceRequired:0b,Custom:7L}").build(at: .zero, dataVersion: version)
                XCTAssertEqual(chosen["PersistenceRequired"], .byte(0))
                XCTAssertEqual(chosen["Custom"], .long(7))
                let value = BlockClipboard(
                    dataVersion: version, size: SIMD3(repeating: 1), palette: [.air],
                    indices: [BlockClipboard.omitted], objects: [], entities: [chosen], entityScope: .entity)
                let copied = try IndividualTemplate.copy(value, kind: .entity).clipboard()
                XCTAssertEqual(copied.entities?.first?["PersistenceRequired"], .byte(0))
                XCTAssertEqual(copied.entities?.first?["Custom"], .long(7))
            }
        }
    }

    func testNonCreaturesAndUnknownVersionsDoNotReceiveCreatureFlags() throws {
        for id in ["minecraft:armor_stand", "minecraft:painting", "minecraft:block_display", "minecraft:arrow", "mod:zombie"] {
            let node = try EntityCreation(identifier: id).build(at: .zero, dataVersion: 3955)
            XCTAssertNil(node["PersistenceRequired"], id)
        }
        let item = try EntityCreation(kind: .item, identifier: "minecraft:stone").build(at: .zero, dataVersion: 3955)
        XCTAssertNil(item["PersistenceRequired"])
        let future = try EntityCreation(identifier: "minecraft:zombie").build(at: .zero, dataVersion: 4325)
        XCTAssertNil(future["PersistenceRequired"])
    }

    func testAttachedTemplatesKeepTheirPositionInsideTheClipboardCell() throws {
        for version in [3955, 4325] {
            for id in ["minecraft:painting", "minecraft:item_frame", "minecraft:glow_item_frame", "minecraft:leash_knot"] {
                let template = try IndividualTemplate.create(kind: .entity, identifier: id, dataVersion: version)
                let value = try template.clipboard()
                let entity = try XCTUnwrap(value.entities?.first)
                XCTAssertEqual(try EntityTree.block(entity), .zero, id)
                XCTAssertEqual(try ObjectAnchors.ownPosition(in: entity, dataVersion: version), .zero, id)
                let columns = try ClipboardColumns.build(value)
                XCTAssertEqual(columns.values.flatMap(\.entities).first?.data, entity, id)
            }
        }
    }

    func testItemsUseDocumentVersionAndKeepCustomStackData() throws {
        let creation = EntityCreation(
            kind: .item, identifier: "mod:gem", count: 32, nbt: #"{CustomRoot:42L,Item:{components:{"mod:data":{value:7}},id:"wrong",Count:1b,Slot:4b}}"#)
        for version in [3700, 3955] {
            let node = try creation.build(at: SIMD3(-2.5, 64, 3.5), dataVersion: version)
            XCTAssertEqual(node["id"], .string("minecraft:item"))
            XCTAssertEqual(node["CustomRoot"], .long(42))
            XCTAssertEqual(node["Item"]?["id"], .string("mod:gem"))
            XCTAssertEqual(node["Item"]?[version >= 3837 ? "count" : "Count"], version >= 3837 ? .int(32) : .byte(32))
            XCTAssertNil(node["Item"]?[version >= 3837 ? "Count" : "count"])
            XCTAssertNil(node["Item"]?["Slot"])
            XCTAssertEqual(node["Item"]?["components"]?["mod:data"]?["value"], .int(7))
            XCTAssertEqual(try EntityTree.position(node), SIMD3(-2.5, 64, 3.5))
            XCTAssertNotNil(EntityIdentity(node))
        }
    }

    func testCustomEntityAndPassengersGetFreshIdentities() throws {
        let template = #"{UUID:[I;1,2,3,4],Custom:7L,Passengers:[{id:"minecraft:pig",UUID:[I;5,6,7,8],Pos:[0d,0d,0d]}]}"#
        let creation = EntityCreation(kind: .entity, identifier: "mod:creature", nbt: template)
        let first = try creation.build(at: SIMD3(0.5, 1, 0.5), dataVersion: 3955)
        let second = try creation.build(at: SIMD3(0.5, 1, 0.5), dataVersion: 3955)
        XCTAssertEqual(first["id"], .string("mod:creature"))
        XCTAssertEqual(first["Custom"], .long(7))
        XCTAssertNotEqual(first["UUID"], second["UUID"])
        XCTAssertNotEqual(first["Passengers"]?.items.first?["UUID"], second["Passengers"]?.items.first?["UUID"])
        XCTAssertNotNil(EntityIdentity.indexed([first, second]))
    }

    func testPlayersInvalidPositionsAndInvalidItemCountsAreRejected() {
        XCTAssertThrowsError(try EntityCreation(identifier: "minecraft:player").build(at: .zero, dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation().build(at: SIMD3(Double.infinity, 0, 0), dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation(kind: .item, identifier: "minecraft:stone", count: 0).build(at: .zero, dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation(nbt: "[]").build(at: .zero, dataVersion: 3955))
    }

    func testPlacementReportsTheInstalledRootIdentityAcrossUndoRedo() async throws {
        let node = try EntityCreation(identifier: "minecraft:cow", nbt: "{Custom:7L}").build(at: SIMD3(0.25, 0, 0.5), dataVersion: 3955)
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [node])
        let point = BlockPosition(x: 20, y: 1, z: 2)
        let source = DocumentSource(
            column: ChunkColumn(address: point.column, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in source }
        let edit = RegionEdit(selection: BlockSelection(point, point), state: .air, clipboard: clipboard, changesBlocks: false)
        let change = try await document.edit([edit], label: "Paste", id: UUID())
        let identity = try XCTUnwrap(change.placedEntityID)
        let installed = try XCTUnwrap(change.view.entities[point.column]?.first)
        XCTAssertNotEqual(identity, EntityIdentity(node))
        XCTAssertEqual(EntityIdentity(installed.data), identity)
        XCTAssertEqual(installed.position, point.vector + SIMD3(0.25, 0, 0.5))
        XCTAssertEqual(installed.data["Custom"], .long(7))
        XCTAssertEqual(installed.data["PersistenceRequired"], .byte(1))
        let undone = try await document.undo(id: UUID())
        XCTAssertNil(undone.placedEntityID)
        let restored = try await document.redo(id: UUID())
        XCTAssertEqual(restored.view.entities[point.column]?.first, installed)
    }
}
