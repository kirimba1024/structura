import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureSpaceTests: XCTestCase {
    func testEntitySnapshotCreatesKnownAirWithoutChangingEntityData() throws {
        let value = entitySnapshot()
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/entity-room.nbt"))
        XCTAssertFalse(source.clipboard.isEntityOnly)
        XCTAssertEqual(source.clipboard.palette, [.air])
        XCTAssertEqual(source.clipboard.indices, [0])
        XCTAssertEqual(source.clipboard.entities, value.entities)
        XCTAssertEqual(source.clipboard.anchorScope, value.anchorScope)
        XCTAssertEqual(source.columns.values.first?.sections[0]?.state(0, 0, 0), .air)
        XCTAssertEqual(value.indices, [BlockClipboard.omitted])
    }

    func testLoadedEntityStructureUsesTheSameKnownSpaceAndKeepsTheOriginalRoot() throws {
        let value = entitySnapshot()
        let root = try StructureFormat.root(value, spongeVersion: nil)
        let bytes = try StructureFormat.encodedRoot(root, extension: "nbt")
        let source = try StructureSource(file: URL(fileURLWithPath: "/in-memory/stored-entity.nbt"), data: bytes)
        XCTAssertEqual(StructureFormat.fullRoot(source.root, blocks: source.blocks), root)
        XCTAssertEqual(source.clipboard.indices, [0])
        XCTAssertEqual(source.clipboard.entities, value.entities)
    }

    func testMixedStructuresKeepRealUnknownCells() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1),
            palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0, BlockClipboard.omitted],
            objects: [], entities: entitySnapshot().entities)
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/unknown-structure.nbt"))
        XCTAssertEqual(source.clipboard.indices, value.indices)
    }

    private func entitySnapshot() -> BlockClipboard {
        let entity = NBT.compound([
            "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "UUID": .ints([1, 2, 3, 4]), "Foreign": .long(9_007_199_254_740_993),
        ])
        return BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted],
            objects: [], entities: [entity], entityScope: .entity)
    }
}
