import Formats
import WorldModel
import XCTest

@testable import Document

final class ItemCountLimitsTests: XCTestCase {
    func testOrdinaryItemWritersShareVersionLimitsAndKeepZeroAsRemovalOnly() throws {
        for (version, maximum) in [(3700, 127), (3837, 99), (3955, 99), (4325, 99)] {
            let root = NBT.compound(["id": .string("minecraft:chest"), "foreign": .long(42)])
            let entity = NBT.compound(["id": .string("minecraft:zombie"), "foreign": .long(42)])
            let template = try IndividualTemplate.create(kind: .item, identifier: "minecraft:diamond", dataVersion: version)
            for count in [1, maximum] {
                for key in ["Items", "Inventory", "EnderItems"] {
                    let changed = try InventoryEditing.update(root, slot: 0, item: "minecraft:diamond", count: count, dataVersion: version, key: key)
                    XCTAssertEqual(ItemStackSchema.countTag(in: changed[key]?.items.first)?.integer, count)
                    XCTAssertEqual(changed["foreign"], .long(42))
                    let empty = try InventoryEditing.update(changed, slot: 0, item: "invalid item", count: 0, dataVersion: version, key: key)
                    XCTAssertEqual(empty[key], .list(type: 10, []))
                    XCTAssertEqual(empty["foreign"], .long(42))
                }
                let equipped = try EntityEquipmentEditing.update(entity, slot: 0, item: "minecraft:diamond", count: count, dataVersion: version)
                let items = try EntityEquipmentEditing.items(equipped, dataVersion: version)
                XCTAssertEqual(ItemStackSchema.countTag(in: items.first)?.integer, count)
                XCTAssertEqual(equipped["foreign"], .long(42))
                let empty = try EntityEquipmentEditing.update(equipped, slot: 0, item: "invalid item", count: 0, dataVersion: version)
                XCTAssertTrue(try EntityEquipmentEditing.items(empty, dataVersion: version).isEmpty)
                let dropped = try EntityCreation(kind: .item, identifier: "minecraft:diamond", count: count).build(at: .zero, dataVersion: version)
                XCTAssertEqual(ItemStackSchema.countTag(in: dropped["Item"])?.integer, count)
                let edited = try template.settingCount(count)
                XCTAssertEqual(ItemStackSchema.countTag(in: try SNBT.decode(edited.text)["Item"])?.integer, count)
                XCTAssertNoThrow(try edited.clipboard())
            }
            for rejected in [-1, maximum + 1, Int.max] {
                XCTAssertThrowsError(try InventoryEditing.update(root, slot: 0, item: "minecraft:diamond", count: rejected, dataVersion: version))
                XCTAssertThrowsError(try EntityEquipmentEditing.update(entity, slot: 0, item: "minecraft:diamond", count: rejected, dataVersion: version))
                XCTAssertThrowsError(try EntityCreation(kind: .item, identifier: "minecraft:diamond", count: rejected).build(at: .zero, dataVersion: version))
                XCTAssertThrowsError(try template.settingCount(rejected))
            }
            XCTAssertThrowsError(try template.settingCount(0))
            XCTAssertThrowsError(try EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 0).build(at: .zero, dataVersion: version))
        }
    }

    func testAnExistingOversizedStackIsKeptWhenEditingAnotherSlotButCannotCreateANewCopy() throws {
        let original = try SNBT.decode("{id:'minecraft:chest',Items:[{Slot:0b,id:'minecraft:diamond',count:127,foreign:42L,components:{'example:empty':[]}}]}")
        let entries = try InventoryEditing.items(original)
        XCTAssertEqual(entries.first?["count"], .int(127))
        let changed = try InventoryEditing.update(original, slot: 1, item: "minecraft:emerald", count: 99, dataVersion: 3955)
        XCTAssertEqual(changed["Items"]?.items.first, entries.first)
        XCTAssertThrowsError(try InventoryItemCopy.read(SNBT.encode(original), slot: 0, key: "Items", path: [], dataVersion: 3955))
        let item = NBT.compound(["id": .string("minecraft:item"), "Item": entries[0], "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])
        let template = IndividualTemplate(kind: .item, state: .air, text: try SNBT.encode(item), dataVersion: 3955, baseline: item)
        XCTAssertThrowsError(try template.clipboard())
        XCTAssertEqual(try SNBT.decode(template.text), item)
    }
}
