import Inspection
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class InventorySearchTests: XCTestCase {
    private func item(_ name: String = "minecraft:diamond", slot: Int8 = 2, legacy: Bool = false) -> NBT {
        .compound(["id": .string(name), "Slot": .byte(slot), legacy ? "Count" : "count": legacy ? .byte(7) : .int(7), "Unknown": .long(42)])
    }

    func testNestedItemsAndTypedPathsPreserveUnknownFields() throws {
        let nested = NBT.compound([
            "id": .string("minecraft:shulker_box"), "Count": .byte(1),
            "tag": .compound(["BlockEntityTag": .compound(["Items": .list(type: 10, [item(legacy: true)])])]),
        ])
        let root = NBT.compound(["Items": .list(type: 10, [nested]), "Unknown": .long(123)])
        var matches: [InventoryMatch] = []
        try InventorySearch.visit(root, text: "diamond") { matches.append($0) }
        let match = try XCTUnwrap(matches.first)
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(match.pathText, "Items[0].tag.BlockEntityTag.Items[0]")
        XCTAssertEqual(match.slot, 2)
        XCTAssertEqual(match.count, 7)
        let path = NBTPath(components: match.path + [.key(match.countKey)])
        let updated = try path.replacing(in: root, with: .byte(1))
        XCTAssertEqual(path.value(in: updated), .byte(1))
        XCTAssertEqual(updated["Unknown"], root["Unknown"])
        XCTAssertEqual(NBTPath(components: match.path + [.key("Unknown")]).value(in: updated), .long(42))
        XCTAssertEqual(path.value(in: root), .byte(7))
    }

    func testEquipmentModStorageAndEnderItemsUseSameWalker() throws {
        let root = NBT.compound([
            "Inventory": .list(type: 10, [item()]), "EnderItems": .list(type: 10, [item(legacy: true)]),
            "mod:storage": .compound(["stack": item("mod:diamond_tool")]), "ArmorItems": .list(type: 10, [item()]),
            "Fake": .compound(["id": .string("minecraft:diamond"), "Count": .byte(0)]),
        ])
        var matches: [InventoryMatch] = []
        try InventorySearch.visit(root, text: "diamond") { matches.append($0) }
        XCTAssertEqual(matches.count, 4)
        XCTAssertTrue(matches.contains { $0.pathText == "EnderItems[0]" })
        XCTAssertTrue(matches.contains { $0.identity == "mod:diamond_tool" })
    }

    func testPassengerInventoryIsFoundOnceAndPointsToItsRootOwner() throws {
        let passenger = NBT.compound([
            "id": .string("minecraft:zombie"), "UUID": .ints([5, 6, 7, 8]),
            "Pos": .list(type: 6, [.double(2), .double(1), .double(2)]), "HandItems": .list(type: 10, [item()]),
        ])
        let root = NBT.compound([
            "id": .string("minecraft:boat"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(2), .double(1), .double(2)]), "Passengers": .list(type: 10, [passenger]),
        ])
        let entities = try WorldEntity.read(.list(type: 10, [root]))
        let point = BlockPosition(x: 2, y: 1, z: 2)
        let object = BlockEntity(position: point, data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [item()])]))
        let column = ChunkColumn(
            address: point.column, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities, blockEntities: [object])
        let result = try ObjectSearch.search([column], text: "diamond", kind: .inventory)
        XCTAssertEqual(result.total, 2)
        XCTAssertEqual(result.matches.last?.entity?.data, root)
        XCTAssertEqual(result.matches.last?.item?.pathText, "Passengers[0].HandItems[0]")
        let excluded = try ObjectSearch.search([column], text: "diamond", kind: .inventory, region: BlockSelection(point, point), cells: [])
        XCTAssertEqual(excluded.total, 0)
    }

    func testNearestLimitCountsAllStacksAndPlayerOwnershipIsExplicit() throws {
        let node = NBT.compound([
            "Pos": .list(type: 6, [.double(2), .double(1), .double(2)]), "Inventory": .list(type: 10, (0..<8).map { item(slot: Int8($0)) }),
            "EnderItems": .list(type: 10, [item()]),
        ])
        let player = PlayerData(
            id: "test", name: "Saved player", file: URL(fileURLWithPath: "/tmp/player.dat"), world: URL(fileURLWithPath: "/tmp"), nested: false, root: node,
            player: node, digest: Data(), dataVersion: 3955)
        let result = try InventorySearch.search([], text: "diamond", players: [player], limit: 2, center: .zero)
        XCTAssertEqual(result.total, 9)
        XCTAssertEqual(result.matches.count, 2)
        XCTAssertFalse(result.isComplete)
        XCTAssertTrue(result.matches.allSatisfy { $0.playerID == "test" && !$0.isCreature })
    }

    func testSearchChecksCancellationAndRejectsExcessiveDepthAndText() throws {
        XCTAssertThrowsError(try InventorySearch.visit(item(), text: "", check: { throw CancellationError() }, record: { _ in }))
        var deep = item()
        for _ in 0..<65 { deep = .compound(["nested": deep]) }
        XCTAssertThrowsError(try InventorySearch.visit(deep, text: "", record: { _ in }))
        XCTAssertThrowsError(try InventorySearch.visit(item(), text: String(repeating: "x", count: 257), record: { _ in }))
    }
}
