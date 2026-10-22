import Inspection
import Voxel
import Meshing
import MapsCore
import WorldModel
@testable import WorldModel
import XCTest
@testable import Shell

final class ObjectSearchTests: XCTestCase {
    func testUUIDSearchFindsRootsPassengersItemsAndLegacyIDsWithoutChangingData() throws {
        func node(_ id: String,_ x: Double,_ fields: [String:NBT]) -> NBT {
            .compound(fields.merging(["id":.string(id),"Pos":.list(type: 6,[.double(x),.double(2),.double(3.5)])]) { _,value in value })
        }
        let passenger = node("minecraft:zombie",3.5,["UUID":.ints([5,6,7,8])])
        let root = node("minecraft:villager",3.5,["UUID":.ints([0x7e8868ed,0x632146c1,Int32(bitPattern: 0xb6dc6494),0x2f216e42]),
            "Passengers":.list(type: 10,[passenger])])
        let item = node("minecraft:item",4.5,["UUID":.ints([9,10,11,12]),"Item":.compound(["id":.string("minecraft:diamond")])])
        let legacy = node("minecraft:pig",5.5,["UUIDMost":.long(Int64(bitPattern: 0xabcdef0123456789)),"UUIDLeast":.long(Int64(bitPattern: 0xabcdef0123456789))])
        let malformed = node("minecraft:cow",6.5,["UUID":.ints([1,2,3])])
        let missing = node("minecraft:sheep",7.5,[:])
        var value = try column(.init(x: 0,z: 0),chests: [])
        value.entities = try WorldEntity.read(.list(type: 10,[root,item,legacy,malformed,missing]))
        let before = value.entities
        for (text,kind,expected) in [
            ("7e8868ed-6321-46c1-b6dc-64942f216e42",ObjectSearchKind.creatures,root),
            ("VILLAGER 7E8868ED-6321-46C1-B6DC-64942F216E42",.all,root),
            ("00000005-0000-0006-0000-000700000008",.creatures,passenger),
            ("diamond 00000009-0000-000a-0000-000b0000000c",.items,item),
            ("abcdef01-2345-6789-abcd-ef0123456789",.creatures,legacy)
        ] {
            let result = try ObjectSearch.search([value],text: text,kind: kind)
            XCTAssertEqual(result.total,1,text)
            XCTAssertEqual(result.matches.first?.entity?.data,expected,text)
        }
        let uuid = "7e8868ed-6321-46c1-b6dc-64942f216e42"
        XCTAssertEqual(try ObjectSearch.search([value],text: uuid,kind: .items).total,0)
        XCTAssertEqual(try ObjectSearch.search([value],text: uuid,kind: .creatures,cells: []).total,0)
        XCTAssertEqual(try ObjectSearch.search([value],text: uuid,kind: .creatures,region: .init(.zero,.zero)).total,0)
        XCTAssertEqual(try ObjectSearch.search([value],text: "00000001-0000-0002-0000-000300000004",kind: .all).total,0)
        XCTAssertEqual(try ObjectSearch.search([value],text: "cow",kind: .creatures).matches.first?.entity?.data,malformed)
        XCTAssertEqual(try ObjectSearch.search([value],text: "sheep",kind: .creatures).matches.first?.entity?.data,missing)
        XCTAssertEqual(value.entities,before)
    }

    func testIndependentCategoryUnionReadsEachColumnOnceAndDoesNotDuplicateBlockData() throws {
        let value = try column(.init(x: 0,z: 0),chests: [.init(x: 3,y: 2,z: 4)],creatures: [("minecraft:pig",SIMD3(2.5,1,1.5)),("minecraft:item",SIMD3(3.5,1,1.5))])
        let blocks = try ObjectSearch.search([value],text: "chest",kinds: [.blocks,.blockData])
        XCTAssertEqual(blocks.total,1); XCTAssertEqual(blocks.searchedColumns,1)
        let entities = try ObjectSearch.search([value],text: "",kinds: [.creatures,.items])
        XCTAssertEqual(Set(entities.matches.map(\.identity)),["minecraft:pig","minecraft:item"])
        XCTAssertEqual(entities.searchedColumns,1)
        let none = try ObjectSearch.search([value],text: "",kinds: [])
        XCTAssertTrue(none.matches.isEmpty)
    }
    func testCreaturesAndDroppedItemsHaveSeparateSearchKinds() throws {
        let value = try column(ColumnAddress(x: 0,z: 0),chests: [],creatures: [
            ("minecraft:item",SIMD3(1.5,1,1.5)),("minecraft:pig",SIMD3(2.5,1,1.5))])
        XCTAssertEqual(try ObjectSearch.search([value],text: "",kind: .creatures).matches.map(\.identity),["minecraft:pig"])
        XCTAssertEqual(try ObjectSearch.search([value],text: "",kind: .items).matches.map(\.identity),["minecraft:item"])
    }

    func testSearchUsesTheWorkersCancellationCheckpointDuringTraversal() throws {
        let value = try column(ColumnAddress(x: 0,z: 0),chests: [])
        var checks = 0
        XCTAssertThrowsError(try ObjectSearch.search([value],text: "stone",kind: .blocks,check: {
            checks += 1
            if checks == 5 { throw CancellationError() }
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks,5)
    }

    private let chest = BlockState(name: "minecraft:chest",properties: ["facing":"north","type":"single","waterlogged":"false"])
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let air = BlockState(name: "minecraft:air",properties: [:])

    private func column(_ address: ColumnAddress,chests: [BlockPosition],creatures: [(String,SIMD3<Double>)] = []) throws -> ChunkColumn {
        var indices = [UInt16](repeating: 1,count: 4096)
        for y in 8..<16 { for i in 0..<256 { indices[y*256+i] = 0 } }
        for p in chests { indices[p.index] = 2 }
        let page = SectionPage(y: 0,palette: [air,stone,chest],indices: indices)
        let objects = chests.map { BlockEntity(position: $0,data: .compound(["id":.string("minecraft:chest"),"x":.int(Int32($0.x)),"y":.int(Int32($0.y)),"z":.int(Int32($0.z))])) }
        let entities = creatures.map { id,p in
            NBT.compound(["id":.string(id),"Pos":.list(type: 6,[.double(p.x),.double(p.y),.double(p.z)])])
        }
        var value = ChunkColumn(address: address,dataVersion: 3955,sections: [0: page],sourceBytes: 0,fingerprint: 0)
        value.blockEntities = objects
        value.entities = try WorldEntity.read(.list(type: 10,entities))
        return value
    }

    func testWordsMatchIdentitiesLikeTheLegacySearch() {
        XCTAssertEqual(ObjectSearch.words("  Armor_Stand  "),["armor","stand"])
        XCTAssertTrue(ObjectSearch.matches("minecraft:armor_stand",words: ["armor","stand"]))
        XCTAssertTrue(ObjectSearch.matches("minecraft:chest[facing=north]",words: ["north"]))
        XCTAssertFalse(ObjectSearch.matches("minecraft:chest",words: ["chest","barrel"]))
        XCTAssertTrue(ObjectSearch.matches("mymod:crate",words: []))
    }

    func testKindsRegionAndCreaturesFirst() throws {
        let first = try column(ColumnAddress(x: 0,z: 0),chests: [BlockPosition(x: 3,y: 2,z: 4)],creatures: [("minecraft:zombie",SIMD3(5.5,3,6.5))])
        let second = try column(ColumnAddress(x: -1,z: 0),chests: [BlockPosition(x: -2,y: 1,z: 1),BlockPosition(x: -3,y: 1,z: 1)])
        let columns = [first,second]

        let everything = try ObjectSearch.search(columns,text: "",kind: .all)
        XCTAssertEqual(everything.total,1+2*8*256)
        XCTAssertTrue(everything.matches[0].isCreature)
        XCTAssertEqual(everything.matches[0].block,BlockPosition(x: 5,y: 3,z: 6))
        XCTAssertEqual(everything.matches.map(\.id),Array(0..<everything.matches.count))

        let chests = try ObjectSearch.search(columns,text: "chest",kind: .blocks)
        XCTAssertEqual(Set(chests.matches.map(\.block)),[BlockPosition(x: 3,y: 2,z: 4),BlockPosition(x: -2,y: 1,z: 1),BlockPosition(x: -3,y: 1,z: 1)])
        XCTAssertEqual(chests.matches.first?.block.x,-3)
        XCTAssertEqual(chests.matches.first?.name,"Chest")

        let data = try ObjectSearch.search(columns,text: "",kind: .blockData)
        XCTAssertEqual(data.total,3); XCTAssertTrue(data.matches.allSatisfy { $0.identity.hasPrefix("minecraft:chest[") })

        let creatures = try ObjectSearch.search(columns,text: "zomb",kind: .creatures)
        XCTAssertEqual(creatures.total,1); XCTAssertEqual(creatures.matches[0].name,"Zombie")
        XCTAssertEqual(creatures.matches[0].position,SIMD3(5.5,3,6.5))

        let region = BlockSelection(BlockPosition(x: -3,y: 0,z: 0),BlockPosition(x: -3,y: 4,z: 4))
        let inside = try ObjectSearch.search(columns,text: "chest",kind: .all,region: region)
        XCTAssertEqual(inside.matches.map(\.block),[BlockPosition(x: -3,y: 1,z: 1)])
        let cells = try ObjectSearch.search(columns,text: "chest",kind: .all,region: region,cells: [])
        XCTAssertEqual(cells.total,0)
    }

    func testLimitKeepsCountingAndRejectsLongText() throws {
        let value = try column(ColumnAddress(x: 0,z: 0),chests: [])
        let limited = try ObjectSearch.search([value],text: "stone",kind: .blocks,limit: 100)
        XCTAssertEqual(limited.matches.count,100); XCTAssertEqual(limited.total,8*256); XCTAssertFalse(limited.isComplete)
        XCTAssertThrowsError(try ObjectSearch.search([value],text: String(repeating: "a",count: 257),kind: .all))
    }
}
