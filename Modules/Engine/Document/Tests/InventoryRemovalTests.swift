import Document
import Formats
import WorldModel
import XCTest

final class InventoryRemovalTests: XCTestCase {
    func testRemovingAnItemDoesNotRequireANewIDAndKeepsOtherSlotsAndFields() throws {
        let root = try SNBT.decode("{Items:[{Slot:0b,id:'minecraft:apple',Count:1b},{Slot:1b,id:'example:part',Count:4s,Foreign:99L}],Foreign:42L}")
        let updated = try InventoryEditing.update(root, slot: 0, item: "", count: 0, dataVersion: 3700)
        XCTAssertEqual(updated["Items"]?.items, [root["Items"]!.items[1]])
        XCTAssertEqual(updated["Foreign"], root["Foreign"])
        let empty = try SNBT.decode("{id:'minecraft:chest',Items:[],Foreign:99L}")
        XCTAssertEqual(try InventoryEditing.update(empty, slot: 0, item: "", count: 0, dataVersion: 3955), empty)
    }

    func testRemovingEquipmentKeepsTheSourceSchemaAndDoesNotInventEmptyEquipment() throws {
        for version in [3700, 3955, 4325] {
            let root = try SNBT.decode("{id:'minecraft:zombie',Foreign:99L}")
            XCTAssertEqual(try EntityEquipmentEditing.update(root, slot: 0, item: "", count: 0, dataVersion: version), root)
            let head = try EntityEquipmentEditing.update(
                root, slot: EntityEquipmentSlot.head.rawValue, item: "minecraft:iron_helmet", count: 1, dataVersion: version)
            let equipped = try EntityEquipmentEditing.update(head, slot: 0, item: "minecraft:iron_sword", count: 1, dataVersion: version)
            let removed = try EntityEquipmentEditing.update(equipped, slot: 0, item: "", count: 0, dataVersion: version)
            let items = try EntityEquipmentEditing.items(removed, dataVersion: version)
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?["id"], .string("minecraft:iron_helmet"))
            XCTAssertEqual(removed["Foreign"], root["Foreign"])
            XCTAssertEqual(removed[version >= 4325 ? "equipment" : "ArmorItems"], head[version >= 4325 ? "equipment" : "ArmorItems"])
        }
    }
}
