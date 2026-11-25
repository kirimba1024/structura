import Document
import Formats
import WorldModel
import XCTest

final class PlayerSupportTests: XCTestCase {
    func testMoveChangesDimensionAndResetsMotionWithoutLosingProfileData() throws {
        let root = try SNBT.decode(
            "{Pos:[1.25d,70.5d,-2.75d],Dimension:'minecraft:overworld',Motion:[0.5d,-2d,1d],FallDistance:8f,Rotation:[12f,3f],Health:9f,Inventory:[],Foreign:9007199254740993L}"
        )
        let destination = try PlayerSupport.destination(x: "-18.125", y: "80.5", z: "21.75", dimension: "minecraft:the_nether")
        let moved = try PlayerSupport.move(root, to: destination)
        XCTAssertEqual(moved["Pos"], .list(type: 6, [.double(-18.125), .double(80.5), .double(21.75)]))
        XCTAssertEqual(moved["Dimension"], .string("minecraft:the_nether"))
        XCTAssertEqual(moved["Motion"], .list(type: 6, [.double(0), .double(0), .double(0)]))
        XCTAssertEqual(moved["FallDistance"], .float(0))
        for key in ["Rotation", "Health", "Inventory", "Foreign"] { XCTAssertEqual(moved[key], root[key]) }
    }

    func testLegacyDimensionsKeepTheirTypeAndUnknownFormatsAreRejected() throws {
        let root = try SNBT.decode("{Pos:[1d,70d,2d],Dimension:0s}")
        XCTAssertEqual(try PlayerSupport.move(root, to: .init(position: SIMD3(1, 70, 2), dimension: "minecraft:the_end"))["Dimension"], .short(1))
        XCTAssertThrowsError(try PlayerSupport.move(root, to: .init(position: SIMD3(1, 70, 2), dimension: "mod:moon")))
        for value in ["NaN", "inf", "oops", "30000001"] {
            XCTAssertThrowsError(try PlayerSupport.destination(x: value, y: "70", z: "0", dimension: "minecraft:overworld"))
        }
        XCTAssertThrowsError(try PlayerSupport.destination(x: "0", y: "2048", z: "0", dimension: "minecraft:overworld"))
        XCTAssertThrowsError(try PlayerSupport.destination(x: "0", y: "70", z: "0", dimension: "Bad Dimension"))
        for extra in ["RootVehicle:{}", "Riding:{}", "Motion:'unknown'", "FallDistance:'unknown'"] {
            XCTAssertThrowsError(
                try PlayerSupport.move(
                    SNBT.decode("{Pos:[1d,70d,2d],Dimension:'minecraft:overworld',\(extra)}"),
                    to: .init(position: SIMD3(2, 71, 3), dimension: "minecraft:overworld")))
        }
    }

    func testDeathLocationIncludesItsDimensionAndDoesNotInventMissingData() throws {
        let root = try SNBT.decode("{LastDeathLocation:{pos:[I;-14,65,9],dimension:'mod:moon',Foreign:5L}}")
        XCTAssertEqual(try PlayerSupport.deathLocation(root), .init(position: SIMD3(-14, 65, 9), dimension: "mod:moon"))
        for text in [
            "{}", "{LastDeathLocation:{}}", "{LastDeathLocation:{pos:[I;1,2],dimension:'minecraft:overworld'}}",
            "{LastDeathLocation:{pos:[I;1,3000,2],dimension:'minecraft:overworld'}}",
        ] {
            XCTAssertThrowsError(try PlayerSupport.deathLocation(SNBT.decode(text)))
        }
    }

    func testInventoryRecoveryCopiesExactItemsAndKeepsOtherProfileFields() throws {
        let current = try SNBT.decode(
            "{Inventory:[{Slot:1b,id:'minecraft:stone',Count:3b}],EnderItems:[],SelectedItemSlot:1,Health:6f,Foreign:9007199254740993L}")
        let backup = try SNBT.decode(
            "{Inventory:[{Slot:103b,id:'minecraft:diamond_helmet',Count:1b,tag:{Foreign:9007199254740993L}}],EnderItems:[{Slot:0b,id:'minecraft:diamond',Count:12b}],SelectedItemSlot:4,Health:20f}"
        )
        let restored = try PlayerSupport.restoreInventory(current, from: backup)
        XCTAssertEqual(restored["Inventory"], backup["Inventory"])
        XCTAssertEqual(restored["SelectedItemSlot"], .int(4))
        for key in ["Health", "Foreign", "EnderItems"] { XCTAssertEqual(restored[key], current[key]) }
        let ender = try PlayerSupport.restoreInventory(current, from: backup, enderChest: true)
        XCTAssertEqual(ender["EnderItems"], backup["EnderItems"])
        XCTAssertEqual(ender["Inventory"], current["Inventory"])
        XCTAssertEqual(ender["SelectedItemSlot"], current["SelectedItemSlot"])
        XCTAssertThrowsError(try PlayerSupport.restoreInventory(current, from: .compound([:])))
        XCTAssertThrowsError(try PlayerSupport.restoreInventory(current, from: SNBT.decode("{Inventory:'unknown'}")))
        XCTAssertThrowsError(try PlayerSupport.restoreInventory(current, from: SNBT.decode("{Inventory:[]}")))
    }

    func testMoveEndsSavedSleepAndPreservesTimerTypesAndForeignSleepData() throws {
        let original = try SNBT.decode(
            "{Pos:[1d,70d,2d],Dimension:'minecraft:overworld',SleepingX:1,SleepingY:70,SleepingZ:2,Foreign:{SleepingX:9L,SleepTimer:'kept',empty:[]}}")
        let destination = PlayerDestination(position: SIMD3(10, 80, 20), dimension: "minecraft:the_nether")
        for timer in [NBT.byte(100), .short(100), .int(100), .long(100), .float(100), .double(100)] {
            guard case .compound(var fields) = original else { return XCTFail("Missing fixture") }
            fields["SleepTimer"] = timer
            let moved = try PlayerSupport.move(.compound(fields), to: destination)
            for key in ["SleepingX", "SleepingY", "SleepingZ"] { XCTAssertNil(moved[key]) }
            XCTAssertEqual(moved["SleepTimer"]?.number, 0)
            XCTAssertEqual(moved["SleepTimer"]?.tag, timer.tag)
            XCTAssertEqual(moved["Foreign"], original["Foreign"])
        }
        let moved = try PlayerSupport.move(original, to: destination)
        XCTAssertNil(moved["SleepTimer"])
    }

    func testUnfamiliarSleepStateDoesNotBecomeAnEmptyBinding() throws {
        let destination = PlayerDestination(position: SIMD3(10, 80, 20), dimension: "minecraft:overworld")
        for fields in ["SleepingX:1", "SleepingX:1,SleepingY:'unknown',SleepingZ:2", "SleepTimer:'unknown'"] {
            let root = try SNBT.decode("{Pos:[1d,70d,2d],Dimension:'minecraft:overworld',\(fields)}")
            XCTAssertThrowsError(try PlayerSupport.move(root, to: destination))
        }
    }
}
