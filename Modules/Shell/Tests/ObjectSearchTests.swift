import Document
import Inspection
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ObjectSearchTests: XCTestCase {
    @MainActor func testDroppedItemSchemaAndNamespaceMatchTheSameIDsInAlgorithmAndSession() async throws {
        try await checkDroppedItemIdentifiers()
    }

    @MainActor private func checkDroppedItemIdentifiers() async throws {
        let identifiers = ["minecraft:diamond", "example:diamond"]
        var value = try column(.init(x: 0, z: 0), chests: [])
        var roots: [NBT] = []
        for identifier in identifiers {
            for key in ["Item", "item"] {
                roots.append(
                    .compound([
                        "id": .string("minecraft:item"), "Pos": .list(type: 6, [.double(Double(roots.count) + 1.5), .double(2), .double(3.5)]),
                        key: .compound(["id": .string(identifier), "count": .int(1), "Foreign": .short(300)]),
                    ]))
            }
        }
        value.entities = try WorldEntity.read(.list(type: 10, roots))
        let original = value
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/item-schema-search")) { address in
            address == original.address ? DocumentSource(column: original, digest: Data([1])) : nil
        }
        let session = ObjectSearchSession(document: document)
        session.inSelection = true
        let region = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        for identifier in identifiers {
            let expected = original.entities.filter { $0.referenceIdentifier == identifier }.map(\.data)
            let target = ObjectSearchTarget(id: identifier, kind: .item)
            let exact = try ObjectSearch.search([original], text: "", kind: .items, target: target)
            let text = try ObjectSearch.search([original], text: identifier, kind: .items)
            XCTAssertEqual(exact.matches.compactMap { $0.entity?.data }, expected)
            XCTAssertEqual(text.matches.compactMap { $0.entity?.data }, expected)
            XCTAssertEqual(try ObjectSearch.search([original], text: identifier, kind: .creatures).total, 0)
            session.chooseTarget(target, kinds: [.items])
            session.find(selection: region, cells: nil, center: .zero)
            await session.waitUntilIdle()
            XCTAssertEqual(session.result?.total, 2)
            session.text = identifier
            session.find(selection: region, cells: nil, center: .zero)
            await session.waitUntilIdle()
            XCTAssertEqual(session.result?.matches.compactMap { $0.entity?.data }, expected)
        }
        let revision = await document.revision
        XCTAssertEqual(revision, 0)
    }

    @MainActor func testCatalogFindUsesExactResourceIDsBeforeCountingAndManualTextOrUUIDRestoresTextSearch() async throws {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        indices[1] = 2
        let page = SectionPage(y: 0, palette: [stone, BlockState(name: "minecraft:stone_bricks", properties: [:]), chest], indices: indices)
        var value = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        func entity(_ id: String, _ uuid: [Int32], _ fields: [String: NBT] = [:]) -> NBT {
            .compound(
                fields.merging(["id": .string(id), "UUID": .ints(uuid), "Pos": .list(type: 6, [.double(2.5), .double(2), .double(3.5)])]) { _, value in value })
        }
        func item(_ id: String) -> NBT { .compound(["id": .string(id), "count": .int(1)]) }
        value.entities = try WorldEntity.read(
            .list(
                type: 10,
                [
                    entity("minecraft:wither_skeleton", [5, 6, 7, 8]), entity("minecraft:wither", [1, 2, 3, 4]),
                    entity("minecraft:item", [9, 10, 11, 12], ["Item": item("minecraft:stone_bricks")]),
                    entity("minecraft:item", [13, 14, 15, 16], ["Item": item("minecraft:stone")]),
                ]))
        value.blockEntities = [
            BlockEntity(
                position: .init(x: 1, y: 0, z: 0),
                data: .compound([
                    "id": .string("minecraft:chest"), "Items": .list(type: 10, [item("minecraft:stone_bricks"), item("minecraft:stone")]),
                ]))
        ]
        let column = value
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/catalog-search")) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let search = ObjectSearchSession(document: document)
        search.inSelection = true
        func find() async {
            search.find(selection: .init(.zero, .init(x: 15, y: 15, z: 15)), cells: nil, center: .zero)
            await search.waitUntilIdle()
        }
        search.chooseTarget(.init(id: "minecraft:wither", kind: .entity), kinds: [.creatures])
        await find()
        XCTAssertEqual(search.result?.total, 1)
        XCTAssertEqual(search.result?.matches.first?.identity, "minecraft:wither")
        search.text = "wither"
        XCTAssertNil(search.target)
        await find()
        XCTAssertEqual(search.result?.total, 2)
        search.chooseTarget(.init(id: "minecraft:wither", kind: .entity), kinds: [.creatures])
        search.text = "00000001-0000-0002-0000-000300000004"
        XCTAssertNil(search.target)
        await find()
        XCTAssertEqual(search.result?.matches.first?.identity, "minecraft:wither")
        let target = ObjectSearchTarget(id: "minecraft:stone", kind: .block)
        search.chooseTarget(target, kinds: [.blocks])
        await find()
        XCTAssertEqual(search.result?.total, 4094)
        XCTAssertTrue(search.result?.matches.allSatisfy { $0.identity == "minecraft:stone" } == true)
        let bounded = try ObjectSearch.search([column], text: target.id, kinds: [.blocks], limit: 1, target: target)
        XCTAssertEqual(bounded.total, 4094)
        XCTAssertEqual(bounded.matches.count, 1)
        search.text = "stone"
        await find()
        XCTAssertEqual(search.result?.total, 4095)
        for kind in [ObjectSearchKind.items, .inventory] {
            search.chooseTarget(.init(id: "minecraft:stone", kind: .item), kinds: [kind])
            await find()
            XCTAssertEqual(search.result?.total, kind == .inventory ? 2 : 1)
            if kind == .inventory {
                XCTAssertTrue(search.result?.matches.allSatisfy { $0.item?.identity == "minecraft:stone" } == true)
            } else {
                XCTAssertEqual(search.result?.matches.first?.entity?.data["Item"]?["id"], .string("minecraft:stone"))
            }
        }
        let revision = await document.revision
        XCTAssertEqual(revision, 0)
    }

    func testUUIDSearchFindsRootsPassengersItemsAndLegacyIDsWithoutChangingData() throws {
        func node(_ id: String, _ x: Double, _ fields: [String: NBT]) -> NBT {
            .compound(fields.merging(["id": .string(id), "Pos": .list(type: 6, [.double(x), .double(2), .double(3.5)])]) { _, value in value })
        }
        let passenger = node("minecraft:zombie", 3.5, ["UUID": .ints([5, 6, 7, 8])])
        let root = node(
            "minecraft:villager", 3.5,
            [
                "UUID": .ints([0x7e88_68ed, 0x6321_46c1, Int32(bitPattern: 0xb6dc_6494), 0x2f21_6e42]),
                "Passengers": .list(type: 10, [passenger]),
            ])
        let item = node("minecraft:item", 4.5, ["UUID": .ints([9, 10, 11, 12]), "Item": .compound(["id": .string("minecraft:diamond")])])
        let legacy = node(
            "minecraft:pig", 5.5, ["UUIDMost": .long(Int64(bitPattern: 0xabcd_ef01_2345_6789)), "UUIDLeast": .long(Int64(bitPattern: 0xabcd_ef01_2345_6789))])
        let malformed = node("minecraft:cow", 6.5, ["UUID": .ints([1, 2, 3])])
        let missing = node("minecraft:sheep", 7.5, [:])
        var value = try column(.init(x: 0, z: 0), chests: [])
        value.entities = try WorldEntity.read(.list(type: 10, [root, item, legacy, malformed, missing]))
        let before = value.entities
        for (text, kind, expected) in [
            ("7e8868ed-6321-46c1-b6dc-64942f216e42", ObjectSearchKind.creatures, root),
            ("VILLAGER 7E8868ED-6321-46C1-B6DC-64942F216E42", .all, root),
            ("00000005-0000-0006-0000-000700000008", .creatures, passenger),
            ("diamond 00000009-0000-000a-0000-000b0000000c", .items, item),
            ("abcdef01-2345-6789-abcd-ef0123456789", .creatures, legacy),
        ] {
            let result = try ObjectSearch.search([value], text: text, kind: kind)
            XCTAssertEqual(result.total, 1, text)
            XCTAssertEqual(result.matches.first?.entity?.data, expected, text)
        }
        let uuid = "7e8868ed-6321-46c1-b6dc-64942f216e42"
        XCTAssertEqual(try ObjectSearch.search([value], text: uuid, kind: .items).total, 0)
        XCTAssertEqual(try ObjectSearch.search([value], text: uuid, kind: .creatures, cells: []).total, 0)
        XCTAssertEqual(try ObjectSearch.search([value], text: uuid, kind: .creatures, region: .init(.zero, .zero)).total, 0)
        XCTAssertEqual(try ObjectSearch.search([value], text: "00000001-0000-0002-0000-000300000004", kind: .all).total, 0)
        XCTAssertEqual(try ObjectSearch.search([value], text: "cow", kind: .creatures).matches.first?.entity?.data, malformed)
        XCTAssertEqual(try ObjectSearch.search([value], text: "sheep", kind: .creatures).matches.first?.entity?.data, missing)
        XCTAssertEqual(value.entities, before)
    }

    func testIndependentCategoryUnionReadsEachColumnOnceAndDoesNotDuplicateBlockData() throws {
        let value = try column(
            .init(x: 0, z: 0), chests: [.init(x: 3, y: 2, z: 4)], creatures: [("minecraft:pig", SIMD3(2.5, 1, 1.5)), ("minecraft:item", SIMD3(3.5, 1, 1.5))])
        let blocks = try ObjectSearch.search([value], text: "chest", kinds: [.blocks, .blockData])
        XCTAssertEqual(blocks.total, 1)
        XCTAssertEqual(blocks.searchedColumns, 1)
        let entities = try ObjectSearch.search([value], text: "", kinds: [.creatures, .items])
        XCTAssertEqual(Set(entities.matches.map(\.identity)), ["minecraft:pig", "minecraft:item"])
        XCTAssertEqual(entities.searchedColumns, 1)
        let none = try ObjectSearch.search([value], text: "", kinds: [])
        XCTAssertTrue(none.matches.isEmpty)
    }
    func testEntitiesIncludeVehiclesAndDecorationsSeparatelyFromDroppedItems() throws {
        let value = try column(
            ColumnAddress(x: 0, z: 0), chests: [],
            creatures: [
                ("minecraft:item", SIMD3(1.5, 1, 1.5)), ("minecraft:pig", SIMD3(2.5, 1, 1.5)),
                ("minecraft:boat", SIMD3(3.5, 1, 1.5)), ("minecraft:item_frame", SIMD3(4.5, 1, 1.5)),
            ])
        XCTAssertEqual(
            Set(try ObjectSearch.search([value], text: "", kind: .creatures).matches.map(\.identity)),
            ["minecraft:pig", "minecraft:boat", "minecraft:item_frame"])
        XCTAssertEqual(try ObjectSearch.search([value], text: "", kind: .items).matches.map(\.identity), ["minecraft:item"])
    }

    func testSearchUsesTheWorkersCancellationCheckpointDuringTraversal() throws {
        let value = try column(ColumnAddress(x: 0, z: 0), chests: [])
        var checks = 0
        XCTAssertThrowsError(
            try ObjectSearch.search(
                [value], text: "stone", kind: .blocks,
                check: {
                    checks += 1
                    if checks == 5 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 5)
    }

    private let chest = BlockState(name: "minecraft:chest", properties: ["facing": "north", "type": "single", "waterlogged": "false"])
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let air = BlockState(name: "minecraft:air", properties: [:])

    private func column(_ address: ColumnAddress, chests: [BlockPosition], creatures: [(String, SIMD3<Double>)] = []) throws -> ChunkColumn {
        var indices = [UInt16](repeating: 1, count: 4096)
        for y in 8..<16 { for i in 0..<256 { indices[y * 256 + i] = 0 } }
        for p in chests { indices[p.index] = 2 }
        let page = SectionPage(y: 0, palette: [air, stone, chest], indices: indices)
        let objects = chests.map {
            BlockEntity(
                position: $0, data: .compound(["id": .string("minecraft:chest"), "x": .int(Int32($0.x)), "y": .int(Int32($0.y)), "z": .int(Int32($0.z))]))
        }
        let entities = creatures.map { id, p in
            NBT.compound(["id": .string(id), "Pos": .list(type: 6, [.double(p.x), .double(p.y), .double(p.z)])])
        }
        var value = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        value.blockEntities = objects
        value.entities = try WorldEntity.read(.list(type: 10, entities))
        return value
    }

    func testWordsMatchIdentitiesLikeTheLegacySearch() {
        XCTAssertEqual(ObjectSearch.words("  Armor_Stand  "), ["armor", "stand"])
        XCTAssertTrue(ObjectSearch.matches("minecraft:armor_stand", words: ["armor", "stand"]))
        XCTAssertTrue(ObjectSearch.matches("minecraft:chest[facing=north]", words: ["north"]))
        XCTAssertFalse(ObjectSearch.matches("minecraft:chest", words: ["chest", "barrel"]))
        XCTAssertTrue(ObjectSearch.matches("mymod:crate", words: []))
    }

    func testKindsRegionAndCreaturesFirst() throws {
        let first = try column(ColumnAddress(x: 0, z: 0), chests: [BlockPosition(x: 3, y: 2, z: 4)], creatures: [("minecraft:zombie", SIMD3(5.5, 3, 6.5))])
        let second = try column(ColumnAddress(x: -1, z: 0), chests: [BlockPosition(x: -2, y: 1, z: 1), BlockPosition(x: -3, y: 1, z: 1)])
        let columns = [first, second]

        let everything = try ObjectSearch.search(columns, text: "", kind: .all)
        XCTAssertEqual(everything.total, 1 + 2 * 8 * 256)
        XCTAssertTrue(everything.matches[0].isCreature)
        XCTAssertEqual(everything.matches[0].block, BlockPosition(x: 5, y: 3, z: 6))
        XCTAssertEqual(everything.matches.map(\.id), Array(0..<everything.matches.count))

        let chests = try ObjectSearch.search(columns, text: "chest", kind: .blocks)
        XCTAssertEqual(
            Set(chests.matches.compactMap(\.block)), [BlockPosition(x: 3, y: 2, z: 4), BlockPosition(x: -2, y: 1, z: 1), BlockPosition(x: -3, y: 1, z: 1)])
        XCTAssertEqual(chests.matches.first?.block?.x, -3)
        XCTAssertEqual(chests.matches.first?.name, "Chest")

        let data = try ObjectSearch.search(columns, text: "", kind: .blockData)
        XCTAssertEqual(data.total, 3)
        XCTAssertTrue(data.matches.allSatisfy { $0.identity.hasPrefix("minecraft:chest[") })

        let creatures = try ObjectSearch.search(columns, text: "zomb", kind: .creatures)
        XCTAssertEqual(creatures.total, 1)
        XCTAssertEqual(creatures.matches[0].name, "Zombie")
        XCTAssertEqual(creatures.matches[0].position, SIMD3(5.5, 3, 6.5))

        let region = BlockSelection(BlockPosition(x: -3, y: 0, z: 0), BlockPosition(x: -3, y: 4, z: 4))
        let inside = try ObjectSearch.search(columns, text: "chest", kind: .all, region: region)
        XCTAssertEqual(inside.matches.compactMap(\.block), [BlockPosition(x: -3, y: 1, z: 1)])
        let cells = try ObjectSearch.search(columns, text: "chest", kind: .all, region: region, cells: [])
        XCTAssertEqual(cells.total, 0)
    }

    func testLimitKeepsCountingAndRejectsLongText() throws {
        let value = try column(ColumnAddress(x: 0, z: 0), chests: [])
        let limited = try ObjectSearch.search([value], text: "stone", kind: .blocks, limit: 100)
        XCTAssertEqual(limited.matches.count, 100)
        XCTAssertEqual(limited.total, 8 * 256)
        XCTAssertFalse(limited.isComplete)
        XCTAssertThrowsError(try ObjectSearch.search([value], text: String(repeating: "a", count: 257), kind: .all))
    }
}
