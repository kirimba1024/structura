import Meshing
import WorldModel
import XCTest

final class IsolationTargetTests: XCTestCase {
    func testEntityIsolationKeepsItsPassengersAndHidesTerrainAndUnrelatedEntities() throws {
        let passenger: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 2]), "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]),
        ])
        let root: NBT = .compound([
            "id": .string("minecraft:boat"), "UUID": .ints([1, 2, 3, 1]), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Passengers": .list(type: 10, [passenger]),
        ])
        let unrelated: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 3]), "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]),
        ])
        let entities = try WorldEntity.read(.list(type: 10, [root, unrelated]))
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.init(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0, entities: entities)
        let mask = IsolationMask(source: BlockSelection(.zero, .init(x: 1, y: 2, z: 1)), entity: entities[0])
        let visible = try mask.column(column)
        XCTAssertTrue(visible.sections.isEmpty)
        XCTAssertEqual(visible.entities.map(\.data), [root, passenger])
        XCTAssertFalse(mask.contains(.zero))
        XCTAssertTrue(mask.containsEntity(entities[1]))
        XCTAssertFalse(mask.containsEntity(entities[2]))
        XCTAssertEqual(column.entities, entities)
    }
}
