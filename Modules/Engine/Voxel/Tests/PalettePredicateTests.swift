import Voxel
import WorldModel
import XCTest

final class PalettePredicateTests: XCTestCase {
    private let address = ColumnAddress(x: -1, z: 2)
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])

    private func column(_ pages: [Int: SectionPage], objects: [BlockEntity] = []) -> ChunkColumn {
        ChunkColumn(address: address, dataVersion: 3955, sections: pages, sourceBytes: 0, fingerprint: 0, blockEntities: objects)
    }

    private func page(_ y: Int, palette: [BlockState], indices: [UInt16]? = nil) -> SectionPage {
        SectionPage(y: y, palette: palette, indices: indices ?? [UInt16](repeating: 0, count: 4096))
    }

    func testNestedStateConditionsKeepNamespacesPropertiesAndSectionLocalIndices() throws {
        let oak = BlockState(name: "minecraft:oak_log", properties: ["axis": "y"])
        let x = BlockState(name: "minecraft:oak_log", properties: ["axis": "x"])
        let mod = BlockState(name: "example:oak_log", properties: ["axis": "y"])
        let extra = BlockState(name: "minecraft:oak_log", properties: ["axis": "y", "waterlogged": "false"])
        let first = [oak, x, mod, extra]
        let second = [x, mod, extra, oak]
        let indices = (0..<4096).map { UInt16($0 % 4) }
        let source = column([0: page(0, palette: first, indices: indices), 1: page(1, palette: second, indices: indices)])
        let bounds = BlockSelection(BlockPosition(x: -16, y: 0, z: 32), BlockPosition(x: -1, y: 31, z: 47))
        let rule = BlockPredicate.all([.solid, .oneOf([.state(oak), .name("example:other")]), .not(.property("protected", "yes"))])
        let changes = try BlockFill.changes(in: source, edit: RegionEdit(selection: bounds, state: glass, predicate: rule))
        XCTAssertEqual(changes.count, 2)
        for change in changes {
            let ids = change.page.y == 0 ? [0, 3] : [2, 3]
            let old = change.page.y == 0 ? first : second
            let expected = Set((0..<4096).filter { ids.contains($0 % 4) })
            XCTAssertEqual(change.changedCells, expected)
            for i in 0..<4096 {
                XCTAssertEqual(change.page.palette[Int(change.page.indices[i])], expected.contains(i) ? glass : old[i % 4])
            }
        }
    }

    func testExactMatchingDoesNotBecomeASubsetOfProperties() throws {
        let oak = BlockState(name: "minecraft:oak_log", properties: ["axis": "y"])
        let extra = BlockState(name: "minecraft:oak_log", properties: ["axis": "y", "waterlogged": "false"])
        let source = column([0: page(0, palette: [oak, extra], indices: (0..<4096).map { UInt16($0 % 2) })])
        let bounds = BlockSelection(BlockPosition(x: -16, y: 0, z: 32), BlockPosition(x: -1, y: 15, z: 47))
        let changes = try BlockFill.changes(in: source, edit: RegionEdit(selection: bounds, state: glass, matching: oak))
        let result = try XCTUnwrap(changes.first)
        XCTAssertEqual(result.changedCells, Set(stride(from: 0, to: 4096, by: 2)))
        XCTAssertEqual(result.page.state(1, 0, 0), extra)
    }

    func testMixedHeightAndTypedNBTConditionsStaySpecificToEachCell() throws {
        let crate = BlockState(name: "example:crate", properties: [:])
        let points = [BlockPosition(x: -16, y: -1, z: 32), BlockPosition(x: -15, y: -1, z: 32), BlockPosition(x: -14, y: 0, z: 32)]
        let objects = zip(points, [NBT.byte(3), .int(3), .byte(3)]).map { p, field in
            BlockEntity(position: p, data: .compound(["id": .string("example:container"), "Custom": field, "Foreign": .long(42)]))
        }
        let source = column([-1: page(-1, palette: [crate]), 0: page(0, palette: [crate])], objects: objects)
        let bounds = BlockSelection(BlockPosition(x: -16, y: -16, z: 32), BlockPosition(x: -14, y: 0, z: 32))
        let inner = try BlockExpression.predicate("example:crate & y=-16..-1 & !nbt.Custom=3 & nbt")
        let rule = BlockPredicate.oneOf([.name("example:missing"), inner])
        let changes = try BlockFill.changes(in: source, edit: RegionEdit(selection: bounds, state: glass, predicate: rule))
        XCTAssertEqual(changes.count, 1)
        let result = try XCTUnwrap(changes.first)
        XCTAssertEqual(result.page.y, -1)
        XCTAssertEqual(result.changedCells, [3840])
        XCTAssertEqual(result.removedObjects, [points[0]])
        XCTAssertEqual(result.page.state(1, 15, 0), crate)
        XCTAssertEqual(source.blockEntities, objects)
    }

    func testRepeatedEditsUseTheCurrentPaletteAfterCompaction() throws {
        let bounds = BlockSelection(BlockPosition(x: -16, y: 0, z: 32), BlockPosition(x: -1, y: 15, z: 47))
        let source = column([0: page(0, palette: [stone])])
        let first = try XCTUnwrap(
            BlockFill.changes(
                in: source,
                edit: RegionEdit(selection: BlockSelection(bounds.lower, bounds.lower), state: glass, predicate: .name(stone.name))
            ).first)
        let edited = column([0: first.page])
        let second = try XCTUnwrap(
            BlockFill.changes(
                in: edited,
                edit: RegionEdit(selection: bounds, state: .air, predicate: .name(stone.name))
            ).first)
        XCTAssertEqual(second.changedCells.count, 4095)
        XCTAssertFalse(second.changedCells.contains(0))
        XCTAssertEqual(second.page.state(0, 0, 0), glass)
        XCTAssertEqual(second.page.state(1, 0, 0), BlockState.air)
    }

    func testStateConditionsDoNotCacheGradientOrSeededPatternResults() throws {
        let source = column([0: page(0, palette: [stone])])
        let bounds = BlockSelection(BlockPosition(x: -16, y: 0, z: 32), BlockPosition(x: -1, y: 0, z: 32))
        let entries = [BlockPattern.Entry(state: stone, weight: 1), BlockPattern.Entry(state: glass, weight: 1)]
        let cases: [(BlockPattern, [Int])] = [
            (BlockPattern(entries: entries, seed: 17, gradient: .x), Array(8..<16)),
            (BlockPattern(entries: entries, seed: 17), [0, 1, 2, 5, 6, 7, 10]),
        ]
        for (pattern, expected) in cases {
            let changes = try BlockFill.changes(in: source, edit: RegionEdit(selection: bounds, state: glass, predicate: .solid, pattern: pattern))
            let result = try XCTUnwrap(changes.first)
            XCTAssertEqual(result.changedCells, Set(expected))
            for x in 0..<16 { XCTAssertEqual(result.page.state(x, 0, 0), expected.contains(x) ? glass : stone) }
        }
    }

    func testSparseSelectionInAFullPaletteKeepsEveryOtherCell() throws {
        let palette = (0..<4096).map { BlockState(name: "example:block_\($0)", properties: [:]) }
        let source = column([0: page(0, palette: palette, indices: (0..<4096).map { UInt16($0) })])
        let point = BlockPosition(x: -1, y: 15, z: 47)
        let changes = try BlockFill.changes(
            in: source,
            edit: RegionEdit(
                selection: BlockSelection(point, point), state: glass,
                predicate: .name("example:block_4095")))
        let result = try XCTUnwrap(changes.first)
        XCTAssertEqual(result.changedCells, [4095])
        for i in 0..<4096 { XCTAssertEqual(result.page.palette[Int(result.page.indices[i])], i == 4095 ? glass : palette[i]) }
    }
}
