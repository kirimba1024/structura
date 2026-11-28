import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class InventoryNBTSaveTests: XCTestCase {
    func testReorderedContainerComponentKeepsTypedItemsThroughWorldSaveAndConflict() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let point = BlockPosition(x: 2, y: 1, z: 2)
        let selection = BlockSelection(point, point)
        let region = fixture.world.appendingPathComponent("region")
        let file = region.appendingPathComponent("r.0.0.mca")
        let containerPath = try NBTPath("Items[0].components.minecraft:container")
        let first = containerItem("minecraft:iron_pickaxe", slot: 2, type: 4)
        let second = containerItem("minecraft:stone", slot: 7, type: 8)
        let stack: NBT = .compound([
            "Slot": .byte(0), "id": .string("minecraft:shulker_box"), "count": .int(1),
            "components": .compound(["minecraft:container": .list(type: 10, [first, second]), "minecraft:custom_data": SaveWorldFixture.typed]),
        ])
        var chunk = try SaveWorldFixture.fields(fixture.root())
        let chest = try XCTUnwrap(chunk["block_entities"]?.items.first)
        let initial = try NBTPath("Items").replacing(in: chest, with: .list(type: 10, [stack]))
        chunk["block_entities"] = .list(type: 10, [initial])
        try AnvilWriter.write([point.column: NBTWriter.encode(.compound(chunk))], to: region)
        let originalBytes = try Data(contentsOf: file)

        let document = fixture.document()
        let original = try await document.readSelection(selection)
        XCTAssertEqual(original.objects.first.map { $0.moved(to: point).data }, initial)
        let changedItem = try NBTPath("item.count").replacing(in: second, with: .int(3))
        let edited = try containerPath.replacing(in: initial, with: .list(type: 10, [changedItem, first]))
        let command = try BlockNBTEdit(
            original: original, point: point, text: SNBT.encode(edited), baseline: SNBT.encode(initial), remove: false
        ).proposal
        _ = try await document.edit(command.validatedEdits(), label: command.label, id: UUID())
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)

        let externalPath = NBTPath(
            components: containerPath.components + [.index(0), .key("item"), .key("components"), .key("minecraft:custom_data"), .key("test:long")])
        let externalChest = try externalPath.replacing(in: initial, with: .long(9_007_199_254_740_997))
        chunk["block_entities"] = .list(type: 10, [externalChest])
        try AnvilWriter.write([point.column: NBTWriter.encode(.compound(chunk))], to: region)
        let externalBytes = try Data(contentsOf: file)
        do {
            _ = try await document.save()
            XCTFail("The external inventory change was overwritten")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: file), externalBytes)
        let pending = await document.status()
        XCTAssertTrue(pending.isDirty)
        XCTAssertTrue(pending.canUndo)

        try originalBytes.write(to: file, options: .atomic)
        _ = try await document.save()
        XCTAssertEqual(try fixture.root()["block_entities"]?.items.first, edited)
        let reopened = try await fixture.document().readSelection(selection)
        XCTAssertEqual(reopened.objects.first.map { $0.moved(to: point).data }, edited)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root()["block_entities"]?.items.first, initial)
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root()["block_entities"]?.items.first, edited)
    }

    func testRemovedChargedProjectileKeepsTheRemainingForeignNBTThroughWorldSave() async throws {
        func projectile(_ id: String, type: UInt8, marker: Int64) -> NBT {
            .compound([
                "id": .string(id), "count": .int(1),
                "components": .compound([
                    "minecraft:custom_data": .compound(["test:empty": .list(type: type, []), "test:long": .long(marker)])
                ]),
            ])
        }
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let point = BlockPosition(x: 2, y: 1, z: 2)
        let selection = BlockSelection(point, point)
        let arrow = projectile("minecraft:arrow", type: 4, marker: 9_007_199_254_740_993)
        let rocket = projectile("minecraft:firework_rocket", type: 8, marker: 9_007_199_254_740_995)
        let crossbow: NBT = .compound([
            "Slot": .byte(0), "id": .string("minecraft:crossbow"), "count": .int(1),
            "components": .compound(["minecraft:charged_projectiles": .list(type: 10, [arrow, rocket])]),
        ])
        var chunk = try SaveWorldFixture.fields(fixture.root())
        let chest = try XCTUnwrap(chunk["block_entities"]?.items.first)
        let initial = try NBTPath("Items").replacing(in: chest, with: .list(type: 10, [crossbow]))
        chunk["block_entities"] = .list(type: 10, [initial])
        try AnvilWriter.write([point.column: NBTWriter.encode(.compound(chunk))], to: fixture.world.appendingPathComponent("region"))

        let document = fixture.document()
        let original = try await document.readSelection(selection)
        XCTAssertEqual(original.objects.first.map { $0.moved(to: point).data }, initial)
        let path = try NBTPath("Items[0].components.minecraft:charged_projectiles")
        let edited = try path.replacing(in: initial, with: .list(type: 10, [rocket]))
        let command = try BlockNBTEdit(
            original: original, point: point, text: SNBT.encode(edited), baseline: SNBT.encode(initial), remove: false
        ).proposal
        _ = try await document.edit(command.validatedEdits(), label: command.label, id: UUID())
        _ = try await document.save()
        let reopened = try await fixture.document().readSelection(selection)
        XCTAssertEqual(reopened.objects.first.map { $0.moved(to: point).data }, edited)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root()["block_entities"]?.items.first, initial)
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root()["block_entities"]?.items.first, edited)
    }

    func testAmbiguousBlockInventoryRefusesBeforeApplyAndUnchangedItemsSurviveUndoRedoSave() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("inventory.nbt")
        let items: [NBT] = [
            .compound(["Slot": .byte(0), "id": .string("minecraft:stone"), "count": .int(1), "mod:\u{e9}": .list(type: 4, [])]),
            .compound(["Slot": .byte(0), "id": .string("minecraft:dirt"), "count": .int(1), "mod:e\u{301}": .list(type: 8, [])]),
        ]
        let data = NBT.compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, items), "CustomName": .string("Before")])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:chest", properties: [:])], indices: [0],
            objects: [BlockEntity(position: .zero, data: data)])
        try StructureFormat.write(value, to: file)
        let before = try Data(contentsOf: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let original = try await document.readSelection(source.bounds)
        let stored = try XCTUnwrap(original.objects.first?.data)
        let baseline = try SNBT.encode(stored)
        let reordered = try NBTPath("Items").replacing(in: stored, with: .list(type: 10, Array(items.reversed())))
        XCTAssertThrowsError(try BlockNBTEdit(original: original, point: .zero, text: SNBT.encode(reordered), baseline: baseline, remove: false)) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous inventory"))
        }
        let unchanged = try await document.readSelection(source.bounds)
        XCTAssertEqual(unchanged.objects, original.objects)
        let emptyHistory = await document.history()
        XCTAssertTrue(emptyHistory.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), before)
        let changed = try NBTPath("CustomName").replacing(in: stored, with: .string("After"))
        let command = try BlockNBTEdit(original: original, point: .zero, text: SNBT.encode(changed), baseline: baseline, remove: false).proposal
        _ = try await document.edit(command.validatedEdits(), label: command.label, id: UUID())
        XCTAssertEqual(try Data(contentsOf: file), before)
        for step in 0..<3 {
            if step == 1 { _ = try await document.undo(id: UUID()) }
            if step == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let reopened = try StructureSource(file: file)
            let saved = try XCTUnwrap(reopened.clipboard.objects.first?.data)
            XCTAssertEqual(saved["Items"], .list(type: 10, items))
            XCTAssertEqual(saved["CustomName"], .string(step == 1 ? "Before" : "After"))
        }
    }

    private func containerItem(_ id: String, slot: Int32, type: UInt8) -> NBT {
        .compound([
            "slot": .int(slot),
            "item": .compound([
                "id": .string(id), "count": .int(1),
                "components": .compound([
                    "minecraft:custom_data": .compound(["test:empty": .list(type: type, []), "test:long": .long(9_007_199_254_740_993)])
                ]),
            ]),
        ])
    }
}
