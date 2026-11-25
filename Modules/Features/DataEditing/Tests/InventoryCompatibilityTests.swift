import DataEditing
import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class InventoryCompatibilityTests: XCTestCase {
    func testCatalogReplacementKeepsRealSavedStacksCompatibleWithTheDestinationGame() async throws {
        let cases: [(Int, Int, String, Bool)] = [
            (3700, 3700, "minecraft:heavy_core", false),
            (3955, 3955, "minecraft:copper_nugget", false),
            (3700, 3700, "minecraft:gold_ingot", true),
            (3955, 3955, "minecraft:heavy_core", true),
            (3700, 3955, "minecraft:heavy_core", true),
            (3955, 3955, "minecraft:knowledge_book", true),
        ]
        for (schema, game, item, accepted) in cases {
            let fixture = try fixture(schema: schema, game: game)
            defer { fixture.remove() }
            let document = fixture.document()
            let point = BlockPosition(x: 2, y: 1, z: 2)
            let selection = BlockSelection(point, point)
            let original = try await document.copy(selection, id: UUID())
            let root = try XCTUnwrap(original.objects.first).moved(to: point).data
            let baseline = try SNBT.encode(root)
            var text = baseline
            let input = InventoryInputSession()
            let editor = input.editor(key: "Items", path: [], dataVersion: schema, gameVersion: game)
            let grid = try InventoryGridData(document: root, key: "Items", path: [], player: false, equipment: false, dataVersion: schema)
            editor.reconcile(entries: grid.entries, owner: grid.owner)
            editor.choose(0, entries: grid.entries)
            editor.chooseCatalogItem(item)
            editor.countText = "64"
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let bytes = try Data(contentsOf: file)
            if accepted {
                try await input.acceptAll(current: { text }, accept: { text = $0 })
                let changed = try SNBT.decode(text).preservingEmptyListTypes(from: root)
                XCTAssertEqual(changed["test:container"], root["test:container"])
                let proposal = try BlockNBTEdit(original: original, point: point, text: text, baseline: baseline, remove: false).proposal
                _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
            } else {
                do {
                    try await input.acceptAll(current: { text }, accept: { text = $0 })
                    XCTFail("An incompatible item must remain unaccepted")
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains(item), error.localizedDescription)
                    XCTAssertTrue(error.localizedDescription.contains(game == 3700 ? "1.20.4" : "1.21.1"), error.localizedDescription)
                }
                XCTAssertEqual(text, baseline)
                XCTAssertEqual(editor.item, item)
                XCTAssertEqual(editor.countText, "64")
                XCTAssertTrue(editor.hasInputChanges)
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(status.canUndo)
                XCTAssertEqual(try Data(contentsOf: file), bytes)
            }
            for phase in 0..<(accepted ? 3 : 1) {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try fixture.root()
                XCTAssertEqual(saved["DataVersion"], .int(Int32(schema)))
                let container = try XCTUnwrap(saved["block_entities"]?.items.first)
                let stored = try XCTUnwrap(container["Items"]?.items.first)
                let expected = accepted && phase != 1 ? item : "minecraft:diamond"
                XCTAssertEqual(stored["id"], .string(expected))
                XCTAssertEqual(stored[schema >= 3837 ? "count" : "Count"], schema >= 3837 ? .int(64) : .byte(64))
                XCTAssertEqual(stored["Foreign"], .long(9_007_199_254_740_993))
                XCTAssertEqual(stored["Empty"], .list(type: 4, []))
                XCTAssertEqual(container["test:container"], root["test:container"])
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
                let level = try WorldMetadata.read(fixture.world.appendingPathComponent("level.dat"))
                XCTAssertEqual(level["Data"]?["DataVersion"], .int(Int32(game)))
                try emit(stored, schema: schema, game: game, expected: expected, name: "s\(schema)-g\(game)-\(item.dropFirst(10))-\(phase)")
            }
        }
    }

    func testEveryInventoryAndEquipmentFormUsesTheSameGameVersionAndPreservesRefusedInput() async throws {
        for key in ["Items", "Inventory", "EnderItems", "Equipment"] {
            let equipment = key == "Equipment"
            let original: NBT = .compound([
                "id": .string(equipment ? "minecraft:armor_stand" : "minecraft:chest"),
                key: .list(type: 10, equipment ? [.compound(["id": .string("minecraft:diamond"), "Count": .byte(64)])] : [stack(schema: 3700)]),
                "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
            ])
            let source = try SNBT.encode(original)
            var text = source
            let input = InventoryInputSession()
            let editor = input.editor(key: key, path: [], dataVersion: 3700, equipment: equipment, gameVersion: 3700)
            let grid = try InventoryGridData(
                document: original, key: key, path: [], player: key == "Inventory" || key == "EnderItems", equipment: equipment, dataVersion: 3700)
            editor.reconcile(entries: grid.entries, owner: grid.owner)
            editor.choose(0, entries: grid.entries)
            editor.chooseCatalogItem("minecraft:heavy_core")
            editor.countText = "64"
            do {
                try await input.acceptAll(current: { text }, accept: { text = $0 })
                XCTFail("Every form must refuse an incompatible catalog item")
            } catch { XCTAssertTrue(error.localizedDescription.contains("minecraft:heavy_core"), error.localizedDescription) }
            XCTAssertEqual(text, source)
            XCTAssertEqual(editor.item, "minecraft:heavy_core")
            XCTAssertEqual(editor.countText, "64")
            let history = editor.historyState
            editor.item = "minecraft:gold_ingot"
            editor.restoreHistory(history)
            do {
                try await input.acceptAll(current: { text }, accept: { text = $0 })
                XCTFail("Restoring draft history must retain the refused catalog choice")
            } catch { XCTAssertTrue(error.localizedDescription.contains("minecraft:heavy_core"), error.localizedDescription) }
            editor.chooseCatalogItem("minecraft:gold_ingot")
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            XCTAssertFalse(editor.hasInputChanges)
            let saved = try SNBT.decode(text).preservingEmptyListTypes(from: original)
            XCTAssertEqual(saved["Foreign"], original["Foreign"])
            XCTAssertEqual(saved["Empty"], original["Empty"])
            let upgraded = InventoryInputSession()
            let next = upgraded.editor(key: key, path: [], dataVersion: 3700, equipment: equipment, gameVersion: 3955)
            let nextGrid = try InventoryGridData(
                document: saved, key: key, path: [], player: key == "Inventory" || key == "EnderItems", equipment: equipment, dataVersion: 3700)
            next.reconcile(entries: nextGrid.entries, owner: nextGrid.owner)
            next.chooseCatalogItem("minecraft:heavy_core")
            try await upgraded.acceptAll(current: { text }, accept: { text = $0 })
            let updated = try SNBT.decode(text)
            let entries = try equipment ? EntityEquipmentEditing.items(updated, dataVersion: 3700) : InventoryEditing.items(updated, key: key)
            XCTAssertEqual(entries.first?["id"], .string("minecraft:heavy_core"))
            XCTAssertEqual(entries.first?["Count"], .byte(64))
        }
    }

    func testAnExistingUnsupportedItemAndAnExplicitCustomIdentifierRemainEditable() async throws {
        for (existing, chosen, catalog) in [
            ("minecraft:heavy_core", "minecraft:heavy_core", true),
            ("minecraft:diamond", "mod:widget", true),
            ("minecraft:diamond", "minecraft:custom_widget", false),
        ] {
            var fields = try SaveWorldFixture.fields(stack(schema: 3700))
            fields["id"] = .string(existing)
            let root = NBT.compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [.compound(fields)])])
            var text = try SNBT.encode(root)
            let input = InventoryInputSession()
            let editor = input.editor(key: "Items", path: [], dataVersion: 3700, gameVersion: 3700)
            let grid = try InventoryGridData(document: root, key: "Items", path: [], player: false, equipment: false, dataVersion: 3700)
            editor.reconcile(entries: grid.entries, owner: grid.owner)
            if catalog { editor.chooseCatalogItem(chosen) } else { editor.item = chosen }
            editor.countText = "63"
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            let saved = try XCTUnwrap(SNBT.decode(text).preservingEmptyListTypes(from: root)["Items"]?.items.first)
            XCTAssertEqual(saved["id"], .string(chosen))
            XCTAssertEqual(saved["Count"], .byte(63))
            XCTAssertEqual(saved["Foreign"], .long(9_007_199_254_740_993))
            XCTAssertEqual(saved["Empty"], .list(type: 4, []))
        }
    }

    func testRestoredDraftKeepsTheGameVersionAndOneCatalogChoice() async throws {
        let root = NBT.compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [stack(schema: 3700)])])
        var text = try SNBT.encode(root)
        let input = InventoryInputSession()
        let editor = input.editor(key: "Items", path: [], dataVersion: 3700, gameVersion: 3955)
        let grid = try InventoryGridData(document: root, key: "Items", path: [], player: false, equipment: false, dataVersion: 3700)
        editor.reconcile(entries: grid.entries, owner: grid.owner)
        var changes = 0
        editor.changed = { changes += 1 }
        editor.chooseCatalogItem("minecraft:heavy_core")
        XCTAssertEqual(changes, 1)
        let restored = InventoryInputSession()
        restored.restoreHistory(input.historyState)
        XCTAssertEqual(restored.historyState.keys.first?.gameVersion, 3955)
        try await restored.acceptAll(current: { text }, accept: { text = $0 })
        let saved = try XCTUnwrap(SNBT.decode(text)["Items"]?.items.first)
        XCTAssertEqual(saved["id"], .string("minecraft:heavy_core"))
        XCTAssertEqual(saved["Count"], .byte(64))
    }

    private func stack(schema: Int) -> NBT {
        .compound([
            "id": .string("minecraft:diamond"), "Slot": .byte(0), schema >= 3837 ? "count" : "Count": schema >= 3837 ? .int(64) : .byte(64),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
    }

    private func fixture(schema: Int, game: Int) throws -> SaveWorldFixture {
        let fixture = try SaveWorldFixture(version: game)
        do {
            let roots = try fixture.original.mapValues { value -> NBT in
                var fields = try SaveWorldFixture.fields(value)
                fields["DataVersion"] = .int(Int32(schema))
                fields["Heightmaps"] = .compound([:])
                fields["sections"] = .list(
                    type: 10,
                    try XCTUnwrap(fields["sections"]?.items).map { value in
                        var section = try SaveWorldFixture.fields(value)
                        if section["Y"]?.integer == 1 {
                            section["block_states"] = .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])])])
                        }
                        return .compound(section)
                    })
                fields["block_entities"] = .list(
                    type: 10,
                    try XCTUnwrap(fields["block_entities"]?.items).map { value in
                        var object = try SaveWorldFixture.fields(value)
                        object["Items"] = .list(type: 10, [stack(schema: schema)])
                        return .compound(object)
                    })
                return .compound(fields)
            }
            try AnvilWriter.write(try roots.mapValues { try NBTWriter.encode($0) }, to: fixture.world.appendingPathComponent("region"))
            let file = fixture.world.appendingPathComponent("level.dat")
            var level = try FileManager.default.fileExists(atPath: file.path) ? SaveWorldFixture.fields(WorldMetadata.read(file)) : NBTCompound()
            var data = try SaveWorldFixture.fields(level["Data"] ?? .compound([:]))
            data["DataVersion"] = .int(Int32(game))
            data["WorldGenSettings"] =
                data["WorldGenSettings"]
                ?? .compound([
                    "dimensions": .compound(["minecraft:overworld": .compound(["type": .string("minecraft:overworld")])])
                ])
            var version = try SaveWorldFixture.fields(data["Version"] ?? .compound([:]))
            version["Id"] = .int(Int32(game))
            version["Name"] = .string(game == 3700 ? "1.20.4" : "1.21.1")
            data["Version"] = .compound(version)
            level["Data"] = .compound(data)
            try Deflater.encode(NBTWriter.encode(.compound(level)), gzip: true).write(to: file)
            return fixture
        } catch {
            fixture.remove()
            throw error
        }
    }

    private func emit(_ item: NBT, schema: Int, game: Int, expected: String, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INVENTORY_COMPATIBILITY_INPUTS"] else { return }
        let record: NBT = .compound([
            "SourceVersion": .int(Int32(schema)), "GameVersion": .int(Int32(game)), "Expected": .string(expected), "Item": item,
        ])
        try SNBT.encode(record).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".snbt"), atomically: true, encoding: .utf8)
    }
}
