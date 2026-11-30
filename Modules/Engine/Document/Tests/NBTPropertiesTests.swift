import Document
import Formats
import WorldModel
import XCTest

final class NBTPropertiesTests: XCTestCase {
    func testEffectRGBAndDyeColorsHaveDifferentControls() throws {
        let effect = try SNBT.decode("{id:\"minecraft:area_effect_cloud\",Color:1193046}")
        let rgb = try XCTUnwrap(NBTProperties.read(effect).first { $0.path == [.key("Color")] })
        XCTAssertEqual(rgb.control, .number)
        XCTAssertEqual(rgb.maximum, 16_777_215)
        XCTAssertEqual(try NBTProperties.replacing(effect, property: rgb, text: "16711680")["Color"], .int(16_711_680))
        let sheep = try SNBT.decode("{id:\"minecraft:sheep\",Color:4b}")
        let wool = try XCTUnwrap(NBTProperties.read(sheep).first { $0.path == [.key("Color")] })
        guard case .choice(let choices) = wool.control else { return XCTFail("Dye selector missing") }
        XCTAssertEqual(choices.count, 16)
    }

    func testItemNamesKeepTheirDifferentMeaningAndPaths() throws {
        let root: NBT = .compound([
            "id": .string("minecraft:stone"), "count": .int(1),
            "components": .compound([
                "minecraft:custom_name": .string("\"special\""), "minecraft:item_name": .string("\"base\""),
            ]),
        ])
        let fields = NBTProperties.read(root)
        let custom = try XCTUnwrap(fields.first { $0.path.last == .key("minecraft:custom_name") })
        let base = try XCTUnwrap(fields.first { $0.path.last == .key("minecraft:item_name") })
        XCTAssertEqual(custom.title, "Custom name")
        XCTAssertEqual(base.title, "Item name")
        XCTAssertNotEqual(custom.path, base.path)
    }

    func testNumericDescriptionsMatchTypedStorageAndCoordinateAcceptanceWithoutChangingSourceData() throws {
        let root = try SNBT.decode(
            "{Health:20f,Age:-1200,foodLevel:4s,XpLevel:9007199254740993L,BurnTime:100s,SpawnRange:4s,Pos:[-0.125d,1.25d,5d],Foreign:9223372036854775807L,Empty:[]}"
        )
        let original = try SNBT.encode(root)
        let fields = NBTProperties.read(root)
        func field(_ key: String) throws -> NBTProperty { try XCTUnwrap(fields.first { $0.path == [.key(key)] }) }
        let health = try field("Health")
        XCTAssertEqual(health.unit, "HP")
        XCTAssertTrue(health.numericHint.contains("Minimum: 0."))
        XCTAssertTrue(health.numericHint.contains("Finite number"))
        let age = try field("Age")
        XCTAssertEqual(age.unit, "ticks")
        XCTAssertEqual(age.text, "-1200")
        XCTAssertFalse(age.numericHint.contains("Minimum:"))
        let food = try field("foodLevel")
        XCTAssertEqual(food.unit, "points")
        XCTAssertTrue(food.numericHint.contains("32,767"))
        XCTAssertTrue(food.numericHint.contains("Allowed: 0…20."))
        let level = try field("XpLevel")
        XCTAssertEqual(level.text, "9007199254740993")
        XCTAssertEqual(level.unit, "levels")
        XCTAssertTrue(level.numericHint.contains("9,223,372,036,854,775,807"))
        XCTAssertEqual(try field("BurnTime").unit, "ticks")
        XCTAssertEqual(try field("SpawnRange").unit, "blocks")
        let height = try XCTUnwrap(fields.first { $0.path == [.key("Pos"), .index(1)] })
        XCTAssertEqual(height.unit, "blocks")
        XCTAssertTrue(height.numericHint.contains("Allowed: -2048 ≤ value < 2048."))
        XCTAssertNoThrow(try PlayerSupport.destination(x: "-0.125", y: "-2048", z: "5", dimension: "minecraft:overworld"))
        XCTAssertThrowsError(try PlayerSupport.destination(x: "-0.125", y: "2048", z: "5", dimension: "minecraft:overworld"))
        XCTAssertEqual(try SNBT.encode(root), original)
        let changed = try NBTProperties.replacing(root, property: age, text: "-600")
        XCTAssertEqual(changed["Age"], .int(-600))
        XCTAssertEqual(changed["XpLevel"], .long(9_007_199_254_740_993))
        XCTAssertEqual(changed["Foreign"], .long(Int64.max))
        XCTAssertEqual(changed["Empty"], root["Empty"])
    }

    func testBooleanPresentationAndEditsKeepTheStoredNumericType() throws {
        let values: [(NBT, NBT)] = [
            (.byte(1), .byte(0)), (.short(1), .short(0)), (.int(1), .int(0)), (.long(1), .long(0)), (.float(1), .float(0)), (.double(1), .double(0)),
        ]
        for (original, expected) in values {
            let root: NBT = .compound(["Silent": original])
            let field = try XCTUnwrap(NBTProperties.read(root).first)
            XCTAssertEqual(field.text, "1")
            XCTAssertEqual(try NBTProperties.replacing(root, property: field, text: "0")["Silent"], expected)
        }
    }

    func testNewCreaturePropertiesCreateOnlyTheChangedByteAndDetectRawConflicts() throws {
        let root = try SNBT.decode("{id:'minecraft:cow',Pos:[0d,1d,2d],Foreign:9007199254740993L}")
        let fields = NBTProperties.read(root, dataVersion: 3955)
        let invulnerable = try XCTUnwrap(fields.first { $0.path == [.key("Invulnerable")] })
        let behavior = try XCTUnwrap(fields.first { $0.path == [.key("NoAI")] })
        XCTAssertNil(invulnerable.original)
        XCTAssertEqual(invulnerable.text, "0")
        XCTAssertEqual(try NBTProperties.replacing(root, property: invulnerable, text: "0"), root)
        let updated = try NBTProperties.replacing(root, property: invulnerable, text: "1")
        XCTAssertEqual(updated["Invulnerable"], .byte(1))
        XCTAssertNil(updated["NoAI"])
        XCTAssertNil(updated["Silent"])
        XCTAssertNil(updated["Health"])
        XCTAssertEqual(updated["Foreign"], root["Foreign"])
        let frozen = try NBTProperties.replacing(updated, property: behavior, text: "1")
        XCTAssertEqual(frozen["NoAI"], .byte(1))
        XCTAssertThrowsError(try NBTProperties.replacing(updated, property: invulnerable, text: "0"))
    }

    func testDefaultPropertiesRequireAKnownEntityAndSupportedSourceSchema() throws {
        for (id, version) in [("example:cow", 3955), ("minecraft:unknown_creature", 3955), ("minecraft:cow", 4786), ("minecraft:cow", 1343)] {
            let root: NBT = .compound(["id": .string(id), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Silent": .byte(1)])
            let fields = NBTProperties.read(root, dataVersion: version)
            XCTAssertFalse(fields.contains { $0.control == .toggle && $0.original == nil }, "\(id) / \(version)")
            XCTAssertEqual(fields.first { $0.path == [.key("Silent")] }?.text, "1")
            XCTAssertEqual(root["Silent"], .byte(1))
        }
        let stack = try SNBT.decode("{id:'minecraft:cow',count:1}")
        XCTAssertFalse(NBTProperties.read(stack).contains { $0.control == .toggle })
        let armorStand = try SNBT.decode("{id:'minecraft:armor_stand',Pos:[0d,0d,0d],Invisible:'mod value',ShowArms:0s}")
        let fields = NBTProperties.read(armorStand)
        XCTAssertFalse(fields.contains { $0.path == [.key("Invisible")] })
        XCTAssertFalse(fields.contains { $0.path == [.key("NoAI")] })
        let arms = try XCTUnwrap(fields.first { $0.path == [.key("ShowArms")] })
        let updated = try NBTProperties.replacing(armorStand, property: arms, text: "1")
        XCTAssertEqual(updated["ShowArms"], .short(1))
        XCTAssertEqual(updated["Invisible"], armorStand["Invisible"])
        XCTAssertNotNil(fields.first { $0.path == [.key("Small")] })
    }

    func testEmptyInventoryDefaultsAreOnlyCreatedForKnownContainers() throws {
        XCTAssertNil(BlockNBTEdit.emptyContainer(for: .init(name: "example:chest", properties: [:]), at: .zero))
        let point = BlockPosition(x: 3, y: 7, z: 9)
        let chest = try XCTUnwrap(BlockNBTEdit.emptyContainer(for: .init(name: "minecraft:chest", properties: [:]), at: point))
        XCTAssertEqual(chest.data["Items"], .list(type: 10, []))
        XCTAssertEqual(chest.data["x"], .int(3))
        XCTAssertEqual(chest.data["y"], .int(7))
        XCTAssertEqual(chest.data["z"], .int(9))
    }

    func testFriendlyChangesPreserveTypesTextStyleAndUnknownData() throws {
        let root = try SNBT.decode(
            "{id:'minecraft:cow',Health:20.0f,Invulnerable:0b,CustomName:'{\"text\":\"Bess\",\"color\":\"gold\",\"mod:style\":3}',Foreign:9007199254740993L,Empty:[]}"
        )
        let fields = NBTProperties.read(root)
        let health = try XCTUnwrap(fields.first { $0.title == "Health" })
        let flag = try XCTUnwrap(fields.first { $0.title == "Cannot take damage" })
        let name = try XCTUnwrap(fields.first { $0.title == "Custom name" })
        XCTAssertEqual(name.text, "Bess")
        var updated = try NBTProperties.replacing(root, property: health, text: "9.5")
        updated = try NBTProperties.replacing(updated, property: flag, text: "1")
        updated = try NBTProperties.replacing(updated, property: name, text: "Daisy")
        XCTAssertEqual(updated["Health"], .float(9.5))
        XCTAssertEqual(updated["Invulnerable"], .byte(1))
        XCTAssertEqual(updated["Foreign"], root["Foreign"])
        XCTAssertEqual(updated["Empty"], root["Empty"])
        let styled = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(updated["CustomName"]!.text!.utf8)) as? [String: Any])
        XCTAssertEqual(styled["text"] as? String, "Daisy")
        XCTAssertEqual(styled["color"] as? String, "gold")
        XCTAssertEqual(styled["mod:style"] as? Int, 3)
        XCTAssertThrowsError(try NBTProperties.replacing(root, property: health, text: "-1"))
        XCTAssertThrowsError(try NBTProperties.replacing(root, property: flag, text: "3"))
        XCTAssertThrowsError(try NBTProperties.replacing(root, property: health, text: "NaN"))
        XCTAssertThrowsError(try NBTProperties.replacing(updated, property: health, text: "10"))
    }

    func testItemNamesCreateTheSourceVersionsSchemaAndKeepOtherComponents() throws {
        for version in [3700, 3955] {
            let count: NBT = version < 3837 ? .byte(3) : .int(3)
            let root: NBT = .compound(["Item": .compound(["id": .string("minecraft:apple"), version < 3837 ? "Count" : "count": count, "Custom": .long(99)])])
            let name = try XCTUnwrap(NBTProperties.read(root, dataVersion: version).first { $0.title == "Custom name" })
            let updated = try NBTProperties.replacing(root, property: name, text: "Lunch")
            let stack = try XCTUnwrap(updated["Item"])
            let component = version < 3837 ? stack["tag"]?["display"]?["Name"] : stack["components"]?["minecraft:custom_name"]
            XCTAssertEqual(NBTProperties.componentText(try XCTUnwrap(component?.text)), "Lunch")
            XCTAssertEqual(stack[version < 3837 ? "Count" : "count"], count)
            XCTAssertEqual(stack["Custom"], .long(99))
        }
    }

    func testEntityFieldsAddressTheExactOwnerAndKeepUnfamiliarComponentsInAdvanced() throws {
        let root = try SNBT.decode(
            "{Entities:[{id:'example:machine',Health:3.0d,CustomName:'{\"translate\":\"example.name\"}',Other:{Health:9f}},{id:'minecraft:cow',Health:20f}]}")
        let fields = NBTProperties.read(root, entities: true)
        XCTAssertFalse(fields.contains { $0.path == [.key("Entities"), .index(0), .key("CustomName")] })
        let health = try XCTUnwrap(fields.first { $0.path == [.key("Entities"), .index(1), .key("Health")] })
        let updated = try NBTProperties.replacing(root, property: health, text: "7")
        XCTAssertEqual(updated["Entities"]?.items[0], root["Entities"]?.items[0])
        XCTAssertEqual(updated["Entities"]?.items[1]["Health"], .float(7))
        let template = try SNBT.decode("{id:'minecraft:cow',Pos:[0d,0d,0d],Foreign:7L}")
        let name = try XCTUnwrap(NBTProperties.read(template).first { $0.title == "Custom name" })
        let named = try NBTProperties.replacing(template, property: name, text: "Bess")
        XCTAssertEqual(NBTProperties.componentText(try XCTUnwrap(named["CustomName"]?.text)), "Bess")
        XCTAssertEqual(named["Foreign"], .long(7))
    }
}
