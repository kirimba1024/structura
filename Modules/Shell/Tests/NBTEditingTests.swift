import Document
import Editing
import Formats
import MapsCore
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class NBTEditingTests: XCTestCase {
    func testKnownContainerInventoriesUseTheirCapacityWithoutHidingCustomSlots() throws {
        for (identifier, count) in [("hopper_minecart", 5), ("crafter", 9), ("chest_minecart", 27), ("hopper", 5), ("furnace", 3)] {
            let root: NBT = .compound(["id": .string("minecraft:" + identifier)])
            XCTAssertTrue(InventoryEditing.containsInventory(root), identifier)
            XCTAssertEqual(try InventoryEditing.visibleSlots(root), Array(0..<count), identifier)
            XCTAssertEqual(try InventoryTargets.read(root, entities: false).map(\.key), ["Items"], identifier)
        }
        let custom: NBT = .compound([
            "id": .string("mod:hopper_minecart"),
            "Items": .list(
                type: 10,
                [
                    .compound(["Slot": .byte(30), "id": .string("mod:item"), "Count": .short(7)])
                ]),
        ])
        XCTAssertTrue(InventoryEditing.containsInventory(custom))
        XCTAssertEqual(try InventoryEditing.visibleSlots(custom), Array(0...30))
        XCTAssertFalse(InventoryEditing.containsInventory(.compound(["id": .string("mod:hopper_minecart")])))
        let crafter = try IndividualTemplate.create(kind: .block, identifier: "minecraft:crafter", dataVersion: 3955)
        XCTAssertEqual(try crafter.clipboard().objects.first?.data["Items"], .list(type: 10, []))
    }

    func testModernPlayerEquipmentKeepsItsMapAndUsesTheSelectedInventoryHand() throws {
        let root = try SNBT.decode(
            #"{id:"minecraft:player",SelectedItemSlot:3,Inventory:[{Slot:3b,id:"minecraft:stone",count:7}],equipment:{head:{id:"minecraft:diamond_helmet"},offhand:{id:"minecraft:shield",components:{"mod:custom":99L}}}}"#
        )
        let equipment = EntityEquipment(root)
        XCTAssertEqual(equipment.armor.last?["id"], .string("minecraft:diamond_helmet"))
        XCTAssertEqual(equipment.hands.compactMap { $0["id"]?.text }, ["minecraft:stone", "minecraft:shield"])
        XCTAssertEqual(equipment.hands.last?["components"]?["mod:custom"], .long(99))
        XCTAssertEqual(try InventoryEditing.visibleSlots(root, key: "Inventory", player: true), Array(0..<36))
        let legacy = try InventoryEditing.update(root, slot: 103, item: "minecraft:iron_helmet", count: 1, dataVersion: 4325, key: "Inventory")
        XCTAssertEqual(EntityEquipment(legacy).armor.last?["id"], .string("minecraft:iron_helmet"))
        XCTAssertEqual(legacy["equipment"], root["equipment"])
    }

    func testSavedPlayerModelReadsWornArmorAndSelectedHandsFromInventory() throws {
        let source =
            #"{id:"minecraft:player",SelectedItemSlot:3,Inventory:[{Slot:103b,id:"minecraft:iron_helmet",count:1,components:{"mod:custom":99L}},{Slot:101b,id:"minecraft:diamond_leggings",count:1},{Slot:3b,id:"minecraft:stone",count:7},{Slot:0b,id:"minecraft:torch",count:2},{Slot:-106b,id:"minecraft:shield",count:1}]}"#
        let root = try SNBT.decode(source)
        let equipment = EntityEquipment(root)
        XCTAssertEqual(equipment.armor.compactMap { $0["id"]?.text }, ["minecraft:diamond_leggings", "minecraft:iron_helmet"])
        XCTAssertEqual(equipment.hands.compactMap { $0["id"]?.text }, ["minecraft:stone", "minecraft:shield"])
        XCTAssertEqual(equipment.armor.last?["components"]?["mod:custom"], .long(99))
        let changed = try InventoryEditing.update(root, slot: 103, item: "minecraft:diamond_helmet", count: 1, dataVersion: 3955, key: "Inventory")
        XCTAssertEqual(EntityEquipment(changed).armor.last?["id"], .string("minecraft:diamond_helmet"))
        XCTAssertEqual(try SNBT.decode(source), root)
        let villager = try NBTPath(components: [.key("id")]).replacing(in: root, with: .string("minecraft:villager"))
        XCTAssertTrue(EntityEquipment(villager).armor.isEmpty)
    }

    func testPlayerEquipmentAndUnusualStoredSlotsRemainVisibleAndTyped() throws {
        let helmet: NBT = .compound([
            "Slot": .byte(103), "id": .string("minecraft:leather_helmet"), "Count": .byte(1), "tag": .compound(["Unknown": .long(99)]),
        ])
        let offhand: NBT = .compound(["Slot": .byte(-106), "id": .string("minecraft:diamond"), "Count": .byte(3)])
        let unusual: NBT = .compound(["Slot": .byte(125), "id": .string("mod:item"), "Count": .short(7)])
        let root: NBT = .compound(["Inventory": .list(type: 10, [helmet, offhand, unusual]), "Keep": .long(73)])
        let slots = try InventoryEditing.visibleSlots(root, key: "Inventory", player: true)
        XCTAssertEqual(slots.count, 42)
        XCTAssertEqual(Set(slots).count, 42)
        XCTAssertTrue(slots.contains(103))
        XCTAssertTrue(slots.contains(-106))
        XCTAssertTrue(slots.contains(125))
        let updated = try InventoryEditing.update(root, slot: 103, item: "minecraft:leather_helmet", count: 2, dataVersion: 3700, key: "Inventory")
        let entries = try InventoryEditing.items(updated, key: "Inventory")
        XCTAssertEqual(entries.first { $0["Slot"]?.integer == 103 }?["Count"], .byte(2))
        XCTAssertEqual(entries.first { $0["Slot"]?.integer == 103 }?["tag"], helmet["tag"])
        XCTAssertEqual(entries.first { $0["Slot"]?.integer == -106 }, offhand)
        XCTAssertEqual(entries.first { $0["Slot"]?.integer == 125 }, unusual)
        XCTAssertEqual(updated["Keep"], .long(73))
        let empty: NBT = .compound(["Inventory": .list(type: 10, [])])
        XCTAssertEqual(try InventoryEditing.visibleSlots(empty, key: "Inventory"), Array(0..<36))
        XCTAssertEqual(try InventoryEditing.visibleSlots(.compound(["EnderItems": .list(type: 10, [])]), key: "EnderItems", player: true), Array(0..<27))
        let custom: NBT = .compound(["Items": .list(type: 10, [unusual])])
        XCTAssertEqual(try InventoryEditing.visibleSlots(custom).last, 125)
    }

    func testSNBTPreservesAllNumericAndArrayTypesAndUnicode() throws {
        let value: NBT = .compound([
            "byte": .byte(-128), "short": .short(32767), "int": .int(-42), "long": .long(Int64.min),
            "float": .float(0.125), "double": .double(-1.0e-20), "bytes": .bytes(Data([0, 128, 255])),
            "ints": .ints([Int32.min, 0, Int32.max]), "longs": .longs([0, UInt64.max, UInt64(1) << 63]),
            "text": .string("Unicode 🐈 \"quoted\"\nline\t\u{0}"), "list": .list(type: 10, [.compound(["id": .string("minecraft:chest")])]),
        ])
        let encoded = try SNBT.encode(value)
        XCTAssertEqual(try SNBT.decode(encoded), value)
        let single = try SNBT.decode("{name:'hello',on:true,off:false,vector:[1.0f,2.0f,3.0f],text:\"\\uD83D\\uDC08\"}")
        XCTAssertEqual(single["text"], .string("🐈"))
        XCTAssertEqual(single["on"], .byte(1))
        XCTAssertEqual(single["vector"]?.tag, 9)
    }

    func testSNBTRejectsAmbiguousOrTruncatedDataAndRetainsEmptyListTypes() throws {
        for text in ["{x:1,x:2}", "{x:[1,2b]}", "{x:[B;128b]}", "{x:9223372036854775808L}", "{x:'unfinished}", "{x:[I;1L]}", "{} trailing"] {
            XCTAssertThrowsError(try SNBT.decode(text), text)
        }
        let previous: NBT = .compound(["Items": .list(type: 10, []), "nested": .compound(["values": .list(type: 4, [])])])
        let parsed = try SNBT.decode("{Items:[],nested:{values:[]}}")
        XCTAssertEqual(try parsed.preservingEmptyListTypes(from: previous), previous)
    }

    func testSNBTStructureSaveAndReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("source.snbt")
        let copy = directory.appendingPathComponent("copy.snbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [BlockState.air], indices: [0, BlockClipboard.omitted], objects: [])
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let alias = directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        XCTAssertThrowsError(try source.export(source.clipboard, to: alias.appendingPathComponent("source.snbt")))
        try source.export(source.clipboard, to: copy)
        let result = try StructureFormat.read(copy)
        XCTAssertEqual(result.indices, value.indices)
        XCTAssertEqual(result.dataVersion, value.dataVersion)
    }

    @MainActor func testInspectorNBTApplyUndoAndStaleInspection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let position = BlockPosition(x: 1, y: 1, z: 1)
        let address = position.column
        let chest = BlockState(name: "minecraft:chest", properties: ["facing": "north", "type": "single"])
        let object = BlockEntity(
            position: position, data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, []), "CustomName": .string("Original")])
        ).moved(to: position)
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [chest], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0, blockEntities: [object])
        let document = WorldDocument(world: directory) { target in target == address ? DocumentSource(column: column, digest: Data([1])) : nil }
        let editing = EditingSession(document: document) { _ in }
        editing.setCorner(position, second: false)
        editing.inspectBlock()
        await editing.waitForAction()
        XCTAssertTrue(editing.objectModel.inspectedObject)
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "Original", with: "Changed")
        editing.proposeNBT()
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.label, "Edit NBT")
        editing.apply()
        await editing.waitForAction()
        let updated = try await document.column(address)
        XCTAssertEqual(updated?.blockEntities.first?.data["CustomName"], .string("Changed"))
        XCTAssertEqual(updated?.blockEntities.first?.data["Items"], .list(type: 10, []))
        editing.undo()
        await editing.waitForAction()
        let undone = try await document.column(address)
        XCTAssertEqual(undone?.blockEntities, [object])
        editing.proposeNBT()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("inspect the current block before applying"))
        editing.inspectBlock()
        await editing.waitForAction()
        editing.proposeNBT(remove: true)
        await editing.waitForAction()
        editing.apply()
        await editing.waitForAction()
        let cleared = try await document.column(address)
        XCTAssertTrue(cleared!.blockEntities.isEmpty)
        editing.undo()
        await editing.waitForAction()
        let restored = try await document.column(address)
        XCTAssertEqual(restored?.blockEntities, [object])
    }
}
