import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class InventoryNBTSaveTests: XCTestCase {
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
}
