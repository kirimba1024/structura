import Concurrency
import DataEditing
import Document
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

@MainActor final class LootInventoryTests: XCTestCase {
    func testInventoryApplySaveUndoRedoPreservesTheChosenModeAndTypedData() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["chest", "barrel", "chest_minecart", "hopper_minecart"] {
            for action in ["add", "replace", "remove"] {
                let entity = name.hasSuffix("minecart")
                let root = try container(name: name, occupied: action != "add", entity: entity)
                let value = BlockClipboard(
                    dataVersion: 3955, size: SIMD3(repeating: 1), palette: [entity ? .air : .init(name: "minecraft:" + name, properties: [:])], indices: [0],
                    objects: entity ? [] : [BlockEntity(position: .zero, data: root)], entities: entity ? [root] : nil)
                let file = folder.appendingPathComponent(name + "-" + action + ".nbt")
                try StructureFormat.write(value, to: file)
                let source = try StructureSource(file: file)
                let backing = DocumentPersistence.structure(source)
                let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
                let original = try await document.readSelection(source.bounds)
                let savedRoot = try stored(original, entity: entity)
                let draft = entity ? NBT.compound(["Entities": .list(type: 10, [savedRoot])]) : savedRoot
                let path: [NBTPath.Component] = entity ? [.key("Entities"), .index(0)] : []
                let baseline = try SNBT.encode(draft)
                var text = baseline
                let inputs = InventoryInputSession()
                let editor = inputs.editor(key: "Items", path: path, dataVersion: 3955)
                let grid = try InventoryGridData(document: draft, key: "Items", path: path, player: false, equipment: false, dataVersion: 3955)
                XCTAssertTrue(grid.loot)
                editor.reconcile(entries: grid.entries, owner: grid.owner)
                editor.choose(0, entries: grid.entries)
                editor.item = action == "add" ? "minecraft:diamond" : "minecraft:emerald"
                editor.countText = action == "add" ? "64" : action == "replace" ? "3" : "0"
                try await inputs.acceptAll(current: { text }, accept: { text = $0 })
                XCTAssertFalse(inputs.hasChanges)
                let changedGrid = try InventoryGridData(
                    document: SNBT.decode(text), key: "Items", path: path, player: false, equipment: false, dataVersion: 3955)
                XCTAssertFalse(changedGrid.loot)
                let proposal =
                    try entity
                    ? EntityNBTEdit(original: original, request: .init(selection: source.bounds), text: text, baseline: baseline, remove: false).proposal
                    : BlockNBTEdit(original: original, point: .zero, text: text, baseline: baseline, remove: false).proposal
                _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
                let accepted = try stored(await document.readSelection(source.bounds), entity: entity)
                XCTAssertNil(accepted["LootTable"])
                XCTAssertNil(accepted["LootTableSeed"])
                XCTAssertEqual(accepted["Foreign"], savedRoot["Foreign"])
                XCTAssertEqual(accepted["Empty"], savedRoot["Empty"])
                XCTAssertEqual(accepted["DeathLootTable"], savedRoot["DeathLootTable"])
                XCTAssertEqual(accepted["Items"]?.items.count, action == "remove" ? 0 : 1)
                if action != "remove" {
                    XCTAssertEqual(accepted["Items"]?.items.first?["id"], .string(action == "add" ? "minecraft:diamond" : "minecraft:emerald"))
                    XCTAssertEqual(ItemStackSchema.countTag(in: accepted["Items"]?.items.first)?.integer, action == "add" ? 64 : 3)
                }
                let history = await document.history()
                XCTAssertEqual(history.cursor, 1)
                for phase in ["items", "undo", "redo"] {
                    if phase == "undo" { _ = try await document.undo(id: UUID()) }
                    if phase == "redo" { _ = try await document.redo(id: UUID()) }
                    _ = try await document.save()
                    let reopened = try stored(StructureSource(file: file).clipboard, entity: entity)
                    XCTAssertEqual(reopened, phase == "undo" ? savedRoot : accepted, "\(name) \(action) \(phase)")
                    let status = await document.status()
                    XCTAssertFalse(status.isDirty)
                    try emit(reopened, name: name + "-" + action + "-" + phase)
                }
            }
        }
    }

    func testReadingAndEditingAnotherFieldKeepLootAndInvalidSlotInputIsRecoverable() async throws {
        let root = try container(name: "chest", occupied: false, entity: false)
        let baseline = try SNBT.encode(root)
        var text = baseline
        let inputs = InventoryInputSession()
        let editor = inputs.editor(key: "Items", path: [], dataVersion: 3955)
        let grid = try InventoryGridData(document: root, key: "Items", path: [], player: false, equipment: false, dataVersion: 3955)
        editor.reconcile(entries: grid.entries, owner: grid.owner)
        editor.choose(0, entries: grid.entries)
        try await inputs.acceptAll(current: { text }, accept: { text = $0 })
        XCTAssertEqual(text, baseline)
        let renamed = try NBTPath("Foreign").replacing(in: root, with: .long(123))
        XCTAssertTrue(InventoryEditing.usesLootTable(renamed))
        editor.item = "minecraft:diamond"
        editor.countText = "100"
        do {
            try await inputs.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("An invalid quantity must preserve the loot mode and pending input")
        } catch {
            XCTAssertEqual(text, baseline)
            XCTAssertEqual(editor.item, "minecraft:diamond")
            XCTAssertEqual(editor.countText, "100")
            XCTAssertTrue(inputs.hasChanges)
        }
        editor.countText = "64"
        try await inputs.acceptAll(current: { text }, accept: { text = $0 })
        XCTAssertNil(try SNBT.decode(text)["LootTable"])
        XCTAssertNil(try SNBT.decode(text)["LootTableSeed"])
        XCTAssertFalse(inputs.hasChanges)
    }

    func testCopyOnlyKeepsLootWhileCopyWithNewQuantityUsesTheSameSlotEdit() async throws {
        for pending in [false, true] {
            let root = try container(name: "chest", occupied: true, entity: false)
            let baseline = try SNBT.encode(root)
            var text = baseline
            let editor = InventorySlotSession(worker: InventoryInputSession.worker)
            let entries = try InventoryGridData(document: root, key: "Items", path: [], player: false, equipment: false, dataVersion: 3955)
            editor.reconcile(entries: entries.entries, owner: entries.owner)
            editor.choose(0, entries: entries.entries)
            if pending { editor.countText = "3" }
            var copied: InventoryItemCopy?
            editor.copyItem(
                source: text, key: "Items", path: [], dataVersion: 3955, current: { text }, updateSource: { text = $0 },
                accept: {
                    copied = $0
                    return true
                })
            await editor.waitUntilIdle()
            let copy = try XCTUnwrap(copied, editor.message)
            let after = try SNBT.decode(text)
            XCTAssertEqual(after["LootTable"], pending ? nil : root["LootTable"])
            XCTAssertEqual(after["LootTableSeed"], pending ? nil : root["LootTableSeed"])
            XCTAssertEqual(copy.identifier, "minecraft:apple")
            XCTAssertEqual(ItemStackSchema.countTag(in: after["Items"]?.items.first)?.integer, pending ? 3 : 1)
        }
    }

    private func stored(_ value: BlockClipboard, entity: Bool) throws -> NBT {
        try XCTUnwrap(entity ? value.entities?.first : value.objects.first?.data)
    }

    private func container(name: String, occupied: Bool, entity: Bool) throws -> NBT {
        var fields = NBTCompound([
            "id": .string("minecraft:" + name), "LootTable": .string("minecraft:chests/simple_dungeon"), "LootTableSeed": .long(42),
            "DeathLootTable": .string("example:drops"), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
            "Items": .list(type: 10, occupied ? [.compound(["Slot": .byte(0), "id": .string("minecraft:apple"), "count": .int(1)])] : []),
        ])
        if entity {
            fields["UUID"] = .ints([1, 2, 3, 4])
            fields["Pos"] = .list(type: 6, [.double(0.25), .double(0), .double(0.25)])
        }
        return .compound(fields)
    }

    private func emit(_ root: NBT, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_LOOT_PROBE_INPUTS"] else { return }
        try SNBT.encode(root).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".snbt"), atomically: true, encoding: .utf8)
    }
}
