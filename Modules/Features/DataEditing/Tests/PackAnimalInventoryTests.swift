import DataEditing
import Document
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PackAnimalInventoryTests: XCTestCase {
    private let path: [NBTPath.Component] = [.key("Entities"), .index(0)]

    func testGridProfilesFollowStoredVersionChestAndStrength() throws {
        var profiles: [[String: Any]] = []
        for version in [3700, 3837, 3955] {
            for kind in ["donkey", "mule", "llama", "trader_llama"] {
                let strengths: [Int?] = kind.hasSuffix("llama") ? [nil, -1, 0, 1, 2, 3, 4, 5, 6] : [nil]
                for chest in [-1, 0, 1] {
                    for strength in strengths {
                        let root = animal(kind, chest: chest < 0 ? nil : .byte(Int8(chest)), strength: strength.map { .int(Int32($0)) })
                        let grid = try grid(root, version: version)
                        XCTAssertTrue(InventoryEditing.containsInventory(root))
                        XCTAssertEqual(grid.capacity, grid.slots.count)
                        if chest != 1 { XCTAssertTrue(grid.slots.isEmpty) }
                        if chest == 1, kind == "donkey" {
                            XCTAssertEqual(grid.slots, Array((version == 3700 ? 2 : 0)..<(version == 3700 ? 17 : 15)))
                        }
                        if chest == 1, kind == "llama", strength == 1 {
                            XCTAssertEqual(grid.slots, version == 3700 ? [2, 3, 4] : [0, 1, 2])
                        }
                        profiles.append([
                            "version": version, "id": kind, "chest": chest, "strength": strength.map { $0 as Any } ?? NSNull(),
                            "slots": grid.slots, "capacity": grid.capacity,
                        ])
                    }
                }
            }
        }
        XCTAssertEqual(profiles.count, 180)
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_PACK_PROBE_INPUTS"] {
            try JSONSerialization.data(withJSONObject: profiles, options: [.sortedKeys]).write(
                to: URL(fileURLWithPath: output).appendingPathComponent("grid-profiles.json"))
        }
    }

    func testStoredCustomSlotsStayVisibleWithoutOfferingEmptyCargoGaps() throws {
        let root = try InventoryEditing.update(
            animal("llama", strength: .int(1)), slot: 26, item: "mod:cargo", count: 64, dataVersion: 3955, allowCustomSlot: true)
        let withNegative = try InventoryEditing.update(root, slot: -128, item: "mod:other", count: 7, dataVersion: 3955, allowCustomSlot: true)
        let shown = try grid(withNegative, version: 3955)
        XCTAssertEqual(shown.capacity, 3)
        XCTAssertEqual(shown.slots, [0, 1, 2, -128, 26])
        let changed = try InventoryEditing.update(withNegative, slot: 26, item: "mod:cargo", count: 63, dataVersion: 3955)
        XCTAssertEqual(changed["test:foreign"], root["test:foreign"])
        XCTAssertEqual(changed["test:empty"], root["test:empty"])
        XCTAssertEqual(try InventoryEditing.items(changed).first { $0["Slot"]?.integer == -128 }, shown.entries[-128])
        XCTAssertThrowsError(try InventoryEditing.update(changed, slot: 3, item: "minecraft:diamond", count: 64, dataVersion: 3955))
        let cleared = try InventoryEditing.update(changed, slot: 26, item: "", count: 0, dataVersion: 3955)
        XCTAssertEqual(try grid(cleared, version: 3955).slots, [0, 1, 2, -128])
        let unknown = NBT.compound(["id": .string("mod:llama"), "Items": .list(type: 10, [])])
        XCTAssertNoThrow(try InventoryEditing.update(unknown, slot: 125, item: "mod:cargo", count: 64, dataVersion: 3955))
    }

    func testOrdinarySlotValidationPrecedesLootChangesAndAllowsRemoval() throws {
        for version in [3700, 3837, 3955] {
            guard case .compound(var fields) = animal("donkey") else { throw WorldError.invalid("Invalid animal fixture") }
            fields["LootTable"] = .string("mod:preserved")
            fields["LootTableSeed"] = .long(9_007_199_254_740_993)
            let root = NBT.compound(fields)
            let invalid = version == 3700 ? 1 : 15
            XCTAssertThrowsError(try InventoryEditing.update(root, slot: invalid, item: "minecraft:diamond", count: 64, dataVersion: version))
            XCTAssertEqual(try InventoryEditing.update(root, slot: invalid, item: "", count: 0, dataVersion: version), root)
            let custom = try InventoryEditing.update(root, slot: invalid, item: "minecraft:diamond", count: 64, dataVersion: version, allowCustomSlot: true)
            XCTAssertNil(custom["LootTable"])
            XCTAssertNil(custom["LootTableSeed"])
            XCTAssertEqual(custom["test:empty"], root["test:empty"])
        }
    }

    func testShrinkingCargoRefusesPendingOrdinaryInputAndKeepsItForAnExplicitCustomSlot() async throws {
        var root = animal("llama", strength: .int(5))
        var text = try SNBT.encode(root)
        let inputs = InventoryInputSession()
        let editor = inputs.editor(key: "Items", path: [], dataVersion: 3955)
        let original = try grid(root, version: 3955)
        editor.reconcile(entries: original.entries, owner: original.owner, slots: original.slots)
        editor.choose(14, entries: [:])
        editor.item = "minecraft:diamond"
        editor.countText = "64"
        root = try NBTPath(components: [.key("Strength")]).replacing(in: root, with: .int(1))
        text = try SNBT.encode(root)
        let shrunk = try grid(root, version: 3955)
        editor.reconcile(entries: shrunk.entries, owner: shrunk.owner, slots: shrunk.slots)
        XCTAssertEqual(editor.selected, 14)
        let unchanged = text
        do {
            try await inputs.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("A formerly valid empty cargo slot must not be accepted after Strength shrinks")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Slot 14"), error.localizedDescription) }
        XCTAssertEqual(text, unchanged)
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertEqual(editor.item, "minecraft:diamond")
        XCTAssertEqual(editor.countText, "64")
        editor.select(
            14, entries: [:], source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", allowCustomSlot: true,
            current: { text }, accept: { text = $0 })
        try await inputs.acceptAll(current: { text }, accept: { text = $0 })
        XCTAssertEqual(try InventoryEditing.items(SNBT.decode(text)).first?["Slot"], .byte(14))
        XCTAssertTrue(editor.input.allowCustomSlot)
        let restored = InventoryInputSession()
        restored.restoreHistory(inputs.historyState)
        XCTAssertTrue(restored.editor(key: "Items", path: [], dataVersion: 3955).input.allowCustomSlot)
    }

    func testInitialLegacySelectionAndCustomZeroSurviveRefreshAndHistory() throws {
        let root = animal("donkey", chest: nil)
        let session = InventoryInputSession()
        let editor = session.editor(key: "Items", path: [], dataVersion: 3700, gameVersion: 3955)
        let legacy = try grid(animal("donkey"), version: 3700)
        editor.reconcile(entries: legacy.entries, owner: legacy.owner, slots: legacy.slots)
        XCTAssertEqual(editor.selected, 2)
        let empty = try grid(root, version: 3700)
        let text = try SNBT.encode(root)
        editor.select(
            0, entries: [:], source: text, key: "Items", path: [], dataVersion: 3700, gameVersion: 3955, acceptance: "", allowCustomSlot: true,
            current: { text }, accept: { _ in })
        editor.reconcile(entries: [:], owner: empty.owner, slots: empty.slots)
        XCTAssertEqual(editor.selected, 0)
        XCTAssertTrue(session.hasNavigation)
        XCTAssertFalse(session.hasChanges)
        let restored = InventoryInputSession()
        restored.restoreHistory(session.historyState)
        let copied = InventoryInputSession()
        copied.restoreSelection(from: restored)
        let next = copied.editor(key: "Items", path: [], dataVersion: 3700, gameVersion: 3955)
        next.reconcile(entries: [:], owner: empty.owner, slots: [])
        XCTAssertTrue(next.input.allowCustomSlot)
        XCTAssertEqual(next.selected, 0)
        XCTAssertEqual(copied.historyState.keys.first?.gameVersion, 3955)
    }

    func testCopyChecksOrdinarySlotsAndDestinationItemsBeforeUpdatingTheDraft() async throws {
        var text = try SNBT.encode(animal("llama", strength: .int(1)))
        let unchanged = text
        let session = InventoryInputSession()
        let editor = session.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(26, entries: [:])
        editor.item = "minecraft:diamond"
        editor.countText = "64"
        var copied = false
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3955, gameVersion: 3955, current: { text }, updateSource: { text = $0 },
            accept: { _ in
                copied = true
                return true
            })
        await editor.waitUntilIdle()
        XCTAssertFalse(copied)
        XCTAssertEqual(text, unchanged)
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertTrue(editor.message.contains("Slot 26"), editor.message)
        editor.select(
            26, entries: [:], source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", allowCustomSlot: true,
            current: { text }, accept: { text = $0 })
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3955, gameVersion: 3955, current: { text }, updateSource: { text = $0 },
            accept: { _ in
                copied = true
                return true
            })
        await editor.waitUntilIdle()
        XCTAssertTrue(copied, editor.message)
        XCTAssertEqual(try InventoryEditing.items(SNBT.decode(text)).first?["Slot"], .byte(26))
        text = try SNBT.encode(animal("donkey"))
        let old = text
        let incompatible = session.editor(key: "Items", path: [], dataVersion: 3700)
        incompatible.choose(2, entries: [:])
        incompatible.chooseCatalogItem("minecraft:heavy_core")
        incompatible.countText = "64"
        copied = false
        incompatible.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3700, gameVersion: 3700, current: { text }, updateSource: { text = $0 },
            accept: { _ in
                copied = true
                return true
            })
        await incompatible.waitUntilIdle()
        XCTAssertFalse(copied)
        XCTAssertEqual(text, old)
        XCTAssertTrue(incompatible.hasInputChanges)
        XCTAssertTrue(incompatible.message.contains("1.20.4"), incompatible.message)
    }

    func testSavedBoundarySlotsSurviveNativeLoadAndUndoRedoAcrossStorageVersions() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (version, game) in [(3700, 3700), (3837, 3837), (3955, 3955), (3700, 3955)] {
            for (kind, strength, count) in [
                ("donkey", 1, 15), ("mule", 1, 15), ("llama", 1, 3), ("trader_llama", 1, 3), ("llama", 5, 15), ("trader_llama", 5, 15),
            ] {
                let first = version == 3700 ? 2 : 0
                for slot in [first, first + count - 1, first + count, 26] {
                    try await exercise(
                        animal(kind, strength: .int(Int32(strength))), version: version, game: game, slot: slot,
                        accepts: slot < first + count, name: "\(kind)-strength\(strength)-slot\(slot)", folder: folder)
                }
            }
        }
        for version in [3700, 3837, 3955] {
            for kind in ["donkey", "mule", "llama", "trader_llama"] {
                try await exercise(
                    animal(kind, chest: nil, strength: .int(1)), version: version, game: version, slot: 0, accepts: false,
                    name: "\(kind)-no-chest", folder: folder)
            }
        }
    }

    func testNativeNumericCargoFieldsPreserveTheirNBTTypes() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fields: [(NBT, NBT, Int)] = [
            (.int(256), .int(5), 0), (.short(257), .int(5), 15), (.float(1.5), .int(5), 15), (.double(-0.5), .int(5), 15),
            (.byte(1), .long(4_294_967_297), 3), (.byte(1), .double(3.5), 9), (.byte(1), .string("5"), 3),
        ]
        for version in [3700, 3837, 3955] {
            for (index, fields) in fields.enumerated() {
                let root = animal("llama", chest: fields.0, strength: fields.1)
                XCTAssertEqual(try grid(root, version: version).capacity, fields.2)
                try await exercise(
                    root, version: version, game: version, slot: version == 3700 ? 2 : 0, accepts: fields.2 > 0,
                    name: "numeric\(index)", folder: folder, history: false)
            }
        }
    }

    private func grid(_ entity: NBT, version: Int) throws -> InventoryGridData {
        try InventoryGridData(document: entity, key: "Items", path: [], player: false, equipment: false, dataVersion: version)
    }

    private func animal(_ kind: String, chest: NBT? = .byte(1), strength: NBT? = nil) -> NBT {
        var result = NBTCompound([
            "id": .string("minecraft:" + kind), "UUID": .ints([0, 0, 0, 42]),
            "Pos": .list(type: 6, [.double(0.25), .double(0), .double(0.25)]), "Tame": .byte(1), "Age": .int(0), "Health": .float(20),
            "Items": .list(type: 10, []), "test:foreign": .long(9_007_199_254_740_993), "test:empty": .list(type: 4, []),
        ])
        result["ChestedHorse"] = chest
        result["Strength"] = strength
        return .compound(result)
    }

    private func exercise(
        _ animal: NBT, version: Int, game: Int, slot: Int, accepts: Bool, name: String, folder: URL, history: Bool = true
    ) async throws {
        let value = BlockClipboard(
            dataVersion: version, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [], entities: [animal])
        let file = folder.appendingPathComponent("s\(version)-g\(game)-\(name).nbt")
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let original = try await document.readSelection(source.bounds)
        let entity = try XCTUnwrap(original.entities?.first)
        let draft = NBT.compound(["Entities": .list(type: 10, [entity])])
        let baseline = try SNBT.encode(draft)
        var text = baseline
        let input = InventoryInputSession()
        let editor = input.editor(key: "Items", path: path, dataVersion: version, gameVersion: game)
        let grid = try InventoryGridData(document: draft, key: "Items", path: path, player: false, equipment: false, dataVersion: version)
        XCTAssertEqual(grid.slots.contains(slot), accepts, name)
        editor.reconcile(entries: grid.entries, owner: grid.owner, slots: grid.slots)
        editor.choose(slot, entries: grid.entries)
        editor.chooseCatalogItem("minecraft:diamond")
        editor.countText = "64"
        let bytes = try Data(contentsOf: file)
        if accepts {
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            let proposal = try EntityNBTEdit(
                original: original, request: .init(selection: source.bounds), text: text, baseline: baseline, remove: false
            ).proposal
            _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
            XCTAssertFalse(input.hasChanges)
        } else {
            do {
                try await input.acceptAll(current: { text }, accept: { text = $0 })
                XCTFail("A rejected cargo slot must keep the input")
            } catch { XCTAssertTrue(error.localizedDescription.contains("Slot \(slot)"), error.localizedDescription) }
            XCTAssertEqual(text, baseline)
            XCTAssertEqual(editor.item, "minecraft:diamond")
            XCTAssertEqual(editor.countText, "64")
            XCTAssertTrue(editor.hasInputChanges)
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
        for phase in 0..<(accepts && history ? 3 : 1) {
            if phase == 1 { _ = try await document.undo(id: UUID()) }
            if phase == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let reopened = try StructureSource(file: file)
            let saved = try XCTUnwrap(reopened.clipboard.entities?.first)
            let expected = accepts && phase != 1 ? 64 : 0
            XCTAssertEqual(reopened.clipboard.dataVersion, version)
            XCTAssertEqual(saved["test:foreign"], entity["test:foreign"])
            XCTAssertEqual(saved["test:empty"], entity["test:empty"])
            XCTAssertEqual(saved["ChestedHorse"], entity["ChestedHorse"])
            XCTAssertEqual(saved["Strength"], entity["Strength"])
            if expected == 0 {
                XCTAssertEqual(saved["Items"]?.items, [])
            } else {
                let stack = try XCTUnwrap(saved["Items"]?.items.first)
                XCTAssertEqual(stack["Slot"], .byte(Int8(slot)))
                XCTAssertEqual(ItemStackSchema.countTag(in: stack), version == 3700 ? .byte(64) : .int(64))
            }
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            if let output = ProcessInfo.processInfo.environment["STRUCTURA_PACK_PROBE_INPUTS"] {
                let record = NBT.compound([
                    "SourceVersion": .int(Int32(version)), "GameVersion": .int(Int32(game)), "Entity": saved,
                    "ExpectedCount": .int(Int32(expected)), "ExpectedCapacity": .int(Int32(grid.capacity)),
                    "ExpectedSlot": .int(Int32(slot - (version == 3700 ? 2 : 0) + (game == 3700 ? 2 : 0))),
                ])
                try SNBT.encode(record).write(
                    to: URL(fileURLWithPath: output).appendingPathComponent("s\(version)-g\(game)-\(name)-p\(phase).snbt"),
                    atomically: true, encoding: .utf8)
            }
        }
    }
}
