import Formats
import WorldModel
import XCTest

@testable import Document

final class EntityEquipmentEditingTests: XCTestCase {
    func testLegacySlotsKeepCountTypesCustomFieldsAndDropChances() throws {
        let root = try SNBT.decode(
            "{id:'minecraft:zombie',Custom:42L,HandItems:[{id:'minecraft:iron_sword',Count:1s,Slot:99b,tag:{Custom:8L}},{}],ArmorItems:[{},{},{},{}],HandDropChances:[0.1f,0.2f]}"
        )
        let updated = try EntityEquipmentEditing.update(
            root, slot: EntityEquipmentSlot.mainhand.rawValue, item: "minecraft:diamond_sword", count: 2, dataVersion: 3700)
        XCTAssertEqual(updated["HandItems"]?.items[0]["Count"], .short(2))
        XCTAssertEqual(updated["HandItems"]?.items[0]["Slot"], .byte(99))
        XCTAssertEqual(updated["HandItems"]?.items[0]["tag"], root["HandItems"]?.items[0]["tag"])
        XCTAssertEqual(updated["HandDropChances"], root["HandDropChances"])
        XCTAssertEqual(updated["Custom"], .long(42))
        XCTAssertNil(updated["equipment"])
        let armored = try EntityEquipmentEditing.update(
            updated, slot: EntityEquipmentSlot.head.rawValue, item: "minecraft:diamond_helmet", count: 1, dataVersion: 3700)
        XCTAssertEqual(armored["ArmorItems"]?.items[3]["Count"], .byte(1))
        let emptied = try EntityEquipmentEditing.update(armored, slot: 0, item: "minecraft:air", count: 0, dataVersion: 3700)
        XCTAssertEqual(emptied["HandItems"]?.items[0], .compound([:]))
        XCTAssertEqual(emptied["ArmorItems"], armored["ArmorItems"])
    }

    func testModernEquipmentPreservesForeignSlotsAndUsesRealPaths() throws {
        let root = try SNBT.decode(
            "{id:'minecraft:zombie',equipment:{head:{id:'minecraft:iron_helmet',Custom:7L},body:{id:'minecraft:leather_horse_armor',count:1},'mod:slot':{x:3b}},drop_chances:{head:0.5f}}"
        )
        let items = try EntityEquipmentEditing.items(root, dataVersion: 4325)
        XCTAssertEqual(items.first?["count"], .int(1))
        XCTAssertNil(root["equipment"]?["head"]?["count"])
        let updated = try EntityEquipmentEditing.update(root, slot: EntityEquipmentSlot.offhand.rawValue, item: "minecraft:shield", count: 1, dataVersion: 4325)
        XCTAssertEqual(updated["equipment"]?["offhand"]?["count"], .int(1))
        XCTAssertNil(updated["equipment"]?["offhand"]?["Slot"])
        XCTAssertEqual(updated["equipment"]?["mod:slot"], root["equipment"]?["mod:slot"])
        XCTAssertEqual(updated["equipment"]?["body"], root["equipment"]?["body"])
        XCTAssertEqual(updated["drop_chances"], root["drop_chances"])
        XCTAssertEqual(EntityEquipmentEditing.path(for: .offhand, in: updated, dataVersion: 4325), [.key("equipment"), .key("offhand")])
    }

    func testNewEquipmentUsesTheDocumentSchemaAndMalformedDataIsRejected() throws {
        let root = NBT.compound(["id": .string("minecraft:zombie")])
        let old = try EntityEquipmentEditing.update(root, slot: 0, item: "minecraft:iron_sword", count: 1, dataVersion: 3955)
        XCTAssertEqual(old["HandItems"]?.items[0]["count"], .int(1))
        XCTAssertNil(old["equipment"])
        let modern = try EntityEquipmentEditing.update(root, slot: 0, item: "minecraft:iron_sword", count: 1, dataVersion: 4325)
        XCTAssertNotNil(modern["equipment"]?["mainhand"])
        XCTAssertNil(modern["HandItems"])
        XCTAssertThrowsError(
            try EntityEquipmentEditing.update(.compound(["equipment": .string("unknown")]), slot: 0, item: "minecraft:iron_sword", count: 1, dataVersion: 4325))
        let legacy = try SNBT.decode("{Equipment:[{},{},{},{},{}]}")
        XCTAssertThrowsError(try EntityEquipmentEditing.update(legacy, slot: 1, item: "minecraft:shield", count: 1, dataVersion: 100))
    }
}
