import Document
import Formats
import WorldModel
import XCTest

final class InventoryLootTests: XCTestCase {
    func testAddingReplacingAndRemovingStoredItemsDisableDeferredLootTogether() throws {
        for version in [3700, 3837, 3955, 4325] {
            for name in ["chest", "barrel", "chest_minecart", "hopper_minecart"] {
                let root = try loot(name: name)
                let added = try InventoryEditing.update(root, slot: 0, item: "minecraft:diamond", count: 64, dataVersion: version)
                let replaced = try InventoryEditing.update(root, slot: 1, item: "minecraft:emerald", count: 3, dataVersion: version)
                let removed = try InventoryEditing.update(root, slot: 1, item: "", count: 0, dataVersion: version)
                for updated in [added, replaced, removed] {
                    XCTAssertNil(updated["LootTable"])
                    XCTAssertNil(updated["LootTableSeed"])
                    XCTAssertEqual(updated["Foreign"], root["Foreign"])
                    XCTAssertEqual(updated["Empty"], root["Empty"])
                    XCTAssertEqual(updated["DeathLootTable"], root["DeathLootTable"])
                }
                XCTAssertEqual(added["Items"]?.items.last, root["Items"]?.items.last)
                XCTAssertEqual(ItemStackSchema.countTag(in: added["Items"]?.items.first)?.integer, 64)
                XCTAssertEqual(replaced["Items"]?.items.first?["id"], .string("minecraft:emerald"))
                XCTAssertEqual(removed["Items"], .list(type: 10, []))
            }
        }
    }

    func testNoOpRemovalAndRejectedInputKeepTheLootModeAndExactFields() throws {
        let root = try loot(name: "chest")
        XCTAssertTrue(InventoryEditing.usesLootTable(root))
        XCTAssertEqual(try InventoryEditing.update(root, slot: 1, item: "minecraft:apple", count: 1, dataVersion: 3955), root)
        XCTAssertEqual(try InventoryEditing.update(root, slot: 0, item: "", count: 0, dataVersion: 3955), root)
        XCTAssertThrowsError(try InventoryEditing.update(root, slot: 0, item: "minecraft:diamond", count: 100, dataVersion: 3955))
        XCTAssertThrowsError(try InventoryEditing.update(root, slot: 0, item: "invalid item", count: 1, dataVersion: 3955))
        guard case .compound(var fields) = root else { return XCTFail("Expected a container compound") }
        fields["LootTable"] = nil
        let ordinary = NBT.compound(fields)
        let updated = try InventoryEditing.update(ordinary, slot: 0, item: "minecraft:diamond", count: 2, dataVersion: 3955)
        XCTAssertEqual(updated["LootTableSeed"], root["LootTableSeed"])
        fields["LootTable"] = .long(42)
        let unknown = NBT.compound(fields)
        let changed = try InventoryEditing.update(unknown, slot: 0, item: "minecraft:diamond", count: 2, dataVersion: 3955)
        XCTAssertEqual(changed["LootTable"], unknown["LootTable"])
        XCTAssertEqual(changed["LootTableSeed"], unknown["LootTableSeed"])
    }

    func testOtherListsEquipmentAndUnrelatedFieldsDoNotSwitchTheLootMode() throws {
        let root = try loot(name: "chest_minecart")
        for key in ["Inventory", "EnderItems"] {
            XCTAssertFalse(InventoryEditing.usesLootTable(root, key: key))
            let changed = try InventoryEditing.update(root, slot: 0, item: "minecraft:diamond", count: 1, dataVersion: 3955, key: key)
            XCTAssertEqual(changed["LootTable"], root["LootTable"])
            XCTAssertEqual(changed["LootTableSeed"], root["LootTableSeed"])
            XCTAssertEqual(changed["Items"], root["Items"])
        }
        let equipped = try EntityEquipmentEditing.update(root, slot: 0, item: "minecraft:iron_sword", count: 1, dataVersion: 3955)
        XCTAssertEqual(equipped["LootTable"], root["LootTable"])
        XCTAssertEqual(equipped["LootTableSeed"], root["LootTableSeed"])
    }

    private func loot(name: String) throws -> NBT {
        try SNBT.decode(
            "{id:'minecraft:\(name)',LootTable:'minecraft:chests/simple_dungeon',LootTableSeed:42L,DeathLootTable:'example:drops',"
                + "Items:[{Slot:1b,id:'minecraft:apple',count:1}],Foreign:9007199254740993L,Empty:[]}")
    }
}
