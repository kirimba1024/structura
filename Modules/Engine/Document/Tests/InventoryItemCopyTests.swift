import Document
import Formats
import Meshing
import TestSupport
import WorldModel
import XCTest

@testable import WorldModel

final class InventoryItemCopyTests: XCTestCase {
    func testCopiesLegacyAndModernStacksWithoutChangingTheirSchemaOrCustomData() throws {
        for version in [3700, 3955] {
            let countKey = version < 3837 ? "Count" : "count"
            let stack: NBT = .compound([
                "Slot": .byte(4), "id": .string("minecraft:diamond"), countKey: version < 3837 ? .byte(7) : .int(7),
                "components": .compound(["mod:custom": .compound(["Large": .long(9_007_199_254_740_993), "Empty": .list(type: 8, [])])]),
                "tag": .compound(["display": .compound(["Name": .string("Treasured diamond")])]),
            ])
            let root: NBT = .compound(["Items": .list(type: 10, [stack])])
            let text = try SNBT.encode(root)
            let copy = try InventoryItemCopy.read(text, slot: 4, key: "Items", path: [], dataVersion: version, baseline: root)
            guard case .compound(var expected) = stack else { return XCTFail("Stack compound") }
            expected["Slot"] = nil
            let clipboard = try copy.template.clipboard()
            XCTAssertEqual(clipboard.entities?.first?["Item"], .compound(expected))
            XCTAssertEqual(copy.identifier, "minecraft:diamond")
            XCTAssertEqual(copy.pathText, "Items[0]")
            XCTAssertEqual(copy.template.dataVersion, version)
            XCTAssertEqual(try SNBT.decode(text)["Items"]?.items.first?["Slot"], .byte(4))
            let another = try InventoryItemCopy.read(text, slot: 4, key: "Items", path: [], dataVersion: version, baseline: root)
            XCTAssertNotEqual(try another.template.clipboard().entities?.first?["UUID"], clipboard.entities?.first?["UUID"])
        }
    }

    func testNestedPassengerInventoryKeepsItsOwnerPathAndOtherStacks() throws {
        let stack: NBT = .compound(["Slot": .short(103), "id": .string("mod:helmet"), "Count": .short(2), "Unknown": .bytes(Data([0, 128, 255]))])
        let root: NBT = .compound([
            "Entities": .list(type: 10, [.compound(["Passengers": .list(type: 10, [.compound(["Inventory": .list(type: 10, [stack])])])])])
        ])
        let path: [NBTPath.Component] = [.key("Entities"), .index(0), .key("Passengers"), .index(0)]
        let copy = try InventoryItemCopy.read(SNBT.encode(root), slot: 103, key: "Inventory", path: path, dataVersion: 3955, baseline: root)
        let item = try XCTUnwrap(copy.template.clipboard().entities?.first?["Item"])
        XCTAssertEqual(copy.pathText, "Entities[0].Passengers[0].Inventory[0]")
        XCTAssertEqual(item["Count"], .short(2))
        XCTAssertNil(item["count"])
        XCTAssertNil(item["Slot"])
        XCTAssertEqual(item["Unknown"], stack["Unknown"])
        XCTAssertEqual(NBTPath(components: path).value(in: root)?["Inventory"]?.items, [stack])
    }

    func testTypedEmptyListsFollowTheSlotWhenTheRawListIsReordered() throws {
        let first: NBT = .compound(["Slot": .byte(0), "id": .string("minecraft:stone"), "count": .int(1), "Custom": .list(type: 8, [])])
        let second: NBT = .compound(["Slot": .byte(1), "id": .string("minecraft:diamond"), "count": .int(2), "Custom": .list(type: 10, [])])
        let baseline: NBT = .compound(["Items": .list(type: 10, [first, second])])
        let edited: NBT = .compound(["Items": .list(type: 10, [second, first])])
        let copy = try InventoryItemCopy.read(SNBT.encode(edited), slot: 0, key: "Items", path: [], dataVersion: 3955, baseline: baseline)
        XCTAssertEqual(copy.pathText, "Items[1]")
        XCTAssertEqual(try copy.template.clipboard().entities?.first?["Item"]?["Custom"], .list(type: 8, []))
    }

    func testRejectsEmptyUnsupportedAndInvalidStacksBeforeCreatingACopy() throws {
        XCTAssertThrowsError(try InventoryItemCopy.read("{Items:[]}", slot: 0, key: "Items", path: [], dataVersion: 3955))
        for item in [
            "{Slot:0b,id:\"minecraft:stone\"}", "{Slot:0b,id:\"minecraft:stone\",count:0}", "{Slot:0b,id:\"minecraft:stone\",count:128}",
            "{Slot:0b,id:\"minecraft:stone[bad=value]\",count:1}",
        ] {
            XCTAssertThrowsError(try InventoryItemCopy.read("{Items:[" + item + "]}", slot: 0, key: "Items", path: [], dataVersion: 3955))
        }
        XCTAssertThrowsError(try InventoryItemCopy.read("{Items:[]}", slot: 0, key: "Items", path: [.key("Missing")], dataVersion: 3955))
        XCTAssertThrowsError(try InventoryItemCopy.read("{Items:[]}", slot: 0, key: "Items", path: [], dataVersion: 3955, check: { throw CancellationError() }))
        { XCTAssertTrue($0 is CancellationError) }
    }
}
