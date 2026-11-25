import Document
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class NBTOutlineTests: XCTestCase {
    private let chest: NBT = .compound([
        "id": .string("minecraft:chest"), "x": .int(1), "y": .int(2), "z": .int(3),
        "Items": .list(
            type: 10,
            [
                .compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(64)]),
                .compound([
                    "Slot": .byte(5), "id": .string("minecraft:shulker_box"), "count": .int(1),
                    "components": .compound(["minecraft:custom_name": .string("Tools"), "weight": .long(9_007_199_254_740_993)]),
                ]),
            ]),
        "CustomName": .string("Loot"),
    ])

    func testRowsFollowExpansionAndSortedKeys() throws {
        XCTAssertEqual(try NBTOutline.rows(chest, expanded: []).map(\.label), ["CustomName", "Items", "id", "x", "y", "z"])
        let items: [NBTPath.Component] = [.key("Items")]
        let second = items + [.index(1)]
        let rows = try NBTOutline.rows(chest, expanded: [items, second])
        XCTAssertEqual(rows.map(\.label), ["CustomName", "Items", "[0]", "[1]", "Slot", "components", "count", "id", "id", "x", "y", "z"])
        XCTAssertEqual(rows[1].summary, "2 entries")
        XCTAssertEqual(rows[3].summary, "4 fields minecraft:shulker_box")
        XCTAssertEqual(NBTOutline.display(.list(type: 8, [.string("a")])), "1 entry")
        XCTAssertEqual(rows[4].depth, 3)
        XCTAssertEqual(rows[4].pathText, "Items[1].Slot")
    }

    func testAlwaysOpenOutlineIncludesNestedLeavesAndKeepsItsBound() throws {
        let rows = try NBTOutline.rows(chest, expanded: [], allExpanded: true, check: {})
        XCTAssertTrue(rows.contains { $0.pathText == "Items[1].components.weight" })
        XCTAssertTrue(rows.contains { $0.pathText == "Items[0].count" })
        let huge = NBT.compound(["values": .list(type: 10, Array(repeating: .compound(["x": .int(1)]), count: 6000))])
        XCTAssertEqual(try NBTOutline.rows(huge, expanded: [], allExpanded: true, check: {}).count, NBTOutline.rowLimit)
        XCTAssertThrowsError(try NBTOutline.rows(chest, expanded: [], allExpanded: true, check: { throw CancellationError() }))
    }

    func testFindReachesCollapsedFieldsAndValues() throws {
        let names = try NBTOutline.matches(chest, text: "custom name").map(\.pathText)
        XCTAssertEqual(names, ["CustomName", "Items[1].components.minecraft:custom_name"])
        XCTAssertEqual(try NBTOutline.matches(chest, text: "Tools").map(\.pathText), ["Items[1].components.minecraft:custom_name"])
        XCTAssertEqual(try NBTOutline.matches(chest, text: "diamond").first?.pathText, "Items[0].id")
        XCTAssertTrue(try NBTOutline.matches(chest, text: "   ").isEmpty)
    }

    func testDisplayedSearchAndScopedPathsRoundTripToExactlyTheShownField() throws {
        var fields = NBTCompound([
            "a.b": .string("target"), "a": .compound(["b": .string("target")]),
            ".edge.": .int(3), "": .int(4), "Items[0]": .int(5), "Items": .list(type: 3, [.int(6)]),
        ])
        fields["\u{e9}.field"] = .int(7)
        fields["e\u{301}.field"] = .int(8)
        let root = NBT.compound(fields)
        let all = try NBTOutline.rows(root, expanded: [], allExpanded: true)
        XCTAssertEqual(Set(all.map { NBTString($0.pathText) }).count, all.count)
        for row in all {
            let parsed = try NBTPath(row.pathText)
            XCTAssertEqual(parsed.components, row.path)
            XCTAssertEqual(parsed.value(in: root), NBTPath(components: row.path).value(in: root))
        }
        let selected: [[NBTPath.Component]] = [[.key("a.b")], [.key("a"), .key("b")]]
        XCTAssertEqual(try NBTOutline.rows(root, expanded: [], paths: selected).map(\.pathText), [#"["a.b"]"#, "a.b"])
        let matches = try NBTOutline.matches(root, text: "target")
        XCTAssertEqual(Set(matches.map { NBTString($0.pathText) }), Set([NBTString(#"["a.b"]"#), NBTString("a.b")]))
        for row in matches {
            let changed = try NBTPath(row.pathText).replacing(in: root, with: .string("changed"))
            let neighbor = NBTPath(components: row.path.count == 1 ? selected[1] : selected[0])
            XCTAssertEqual(neighbor.value(in: changed), .string("target"))
        }
    }

    func testSetKeepsTypesAndExactLongs() throws {
        let count: [NBTPath.Component] = [.key("Items"), .index(0), .key("count")]
        let changed = try NBTOutline.replacing(chest, at: count, text: "12")
        XCTAssertEqual(NBTPath(components: count).value(in: changed), .int(12))
        let slot: [NBTPath.Component] = [.key("Items"), .index(0), .key("Slot")]
        XCTAssertEqual(NBTPath(components: slot).value(in: try NBTOutline.replacing(chest, at: slot, text: "7b")), .byte(7))
        XCTAssertThrowsError(try NBTOutline.replacing(chest, at: slot, text: "300"))
        let weight: [NBTPath.Component] = [.key("Items"), .index(1), .key("components"), .key("weight")]
        let exact = try NBTOutline.replacing(chest, at: weight, text: "9007199254740995")
        XCTAssertEqual(NBTPath(components: weight).value(in: exact), .long(9_007_199_254_740_995))
        XCTAssertEqual(NBTOutline.editingText(.long(9_007_199_254_740_993)), "9007199254740993")
        let name: [NBTPath.Component] = [.key("CustomName")]
        XCTAssertEqual(
            NBTPath(components: name).value(in: try NBTOutline.replacing(chest, at: name, text: "  Spaced \"quote\" ")), .string("  Spaced \"quote\" "))
        XCTAssertThrowsError(try NBTOutline.replacing(chest, at: [.key("Items")], text: "[]"))
        XCTAssertThrowsError(try NBTOutline.replacing(chest, at: [.key("Missing")], text: "1"))
        XCTAssertNoThrow(try SNBT.decode(SNBT.encode(exact)))
    }
}
