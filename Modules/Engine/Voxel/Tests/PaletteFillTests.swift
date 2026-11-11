import Formats
import Voxel
import WorldModel
import XCTest

final class PaletteFillTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    private let address = ColumnAddress(x: -1, z: 2)
    private var selection: BlockSelection {
        BlockSelection(BlockPosition(x: -16, y: -16, z: 32), BlockPosition(x: -1, y: -1, z: 47))
    }

    private func column(palette: [BlockState], indices: [UInt16], objects: [BlockEntity] = []) -> ChunkColumn {
        ChunkColumn(
            address: address, dataVersion: 3955, sections: [-1: SectionPage(y: -1, palette: palette, indices: indices)],
            sourceBytes: 0, fingerprint: 0, blockEntities: objects)
    }

    func testFullSectionMatchesCellwiseEditsForPaletteCollisionsAndUnusedEntries() throws {
        let log = BlockState(name: "example:log", properties: ["axis": "y", "foreign": "keep"])
        let palettes = [[stone, dirt, glass], [glass, stone, stone, dirt, .omitted], [stone, log, .air, dirt]]
        let rules: [BlockPredicate] = [
            .any, .name(stone.name), .not(.air), .property("axis", "y"),
            .oneOf([.name(stone.name), .name(dirt.name)]),
        ]
        let cells = Set(
            (0..<4096).map { i in
                BlockPosition(x: selection.lower.x + i % 16, y: selection.lower.y + i / 256, z: selection.lower.z + i / 16 % 16)
            })
        for palette in palettes {
            for rule in rules {
                let indices = (0..<4096).map { UInt16(($0 * 7 + 2) % (palette.contains(.omitted) ? palette.count - 1 : palette.count)) }
                let source = column(palette: palette, indices: indices)
                let full = try BlockFill.changes(in: source, edit: RegionEdit(selection: selection, state: glass, predicate: rule))
                let cellwise = try BlockFill.changes(in: source, edit: RegionEdit(selection: selection, state: glass, predicate: rule, cells: cells))
                XCTAssertEqual(full.count, cellwise.count)
                for (actual, expected) in zip(full, cellwise) {
                    XCTAssertEqual(actual.changedCells, expected.changedCells)
                    XCTAssertEqual(actual.removedObjects, expected.removedObjects)
                    XCTAssertEqual(actual.addedObjects, expected.addedObjects)
                    for i in 0..<4096 {
                        XCTAssertEqual(actual.page.palette[Int(actual.page.indices[i])], expected.page.palette[Int(expected.page.indices[i])])
                    }
                    XCTAssertFalse(actual.page.palette.contains(.omitted))
                }
                XCTAssertEqual(source.sections[-1]?.indices, SectionIndices(indices))
            }
        }
    }

    func testReplacementKeepsPackedIndicesAndOnlyRemovesChangedBlockEntities() throws {
        let first = selection.lower
        let second = BlockPosition(x: first.x + 1, y: first.y, z: first.z)
        let objects = [first, second].map {
            BlockEntity(
                position: $0,
                data: .compound([
                    "id": .string("example:container"),
                    "Foreign": .list(type: 4, [.long(42)]), "Typed": .byte(7),
                ]))
        }
        let source = column(palette: [stone, dirt], indices: (0..<4096).map { UInt16($0 % 2) }, objects: objects)
        let change = try XCTUnwrap(
            BlockFill.changes(
                in: source,
                edit: RegionEdit(selection: selection, state: glass, matching: stone)
            ).first)
        XCTAssertEqual(change.page.palette, [glass, dirt])
        XCTAssertEqual(change.page.indices, source.sections[-1]?.indices)
        XCTAssertEqual(change.changedCells, Set(stride(from: 0, to: 4096, by: 2)))
        XCTAssertEqual(change.removedObjects, [first])
        XCTAssertTrue(change.addedObjects.isEmpty)
        XCTAssertEqual(source.blockEntities, objects)
        XCTAssertEqual(source.sections[-1]?.palette, [stone, dirt])
    }

    func testUnusedMatchesAndEquivalentStatesRemainNoOps() throws {
        let source = column(palette: [stone, glass, dirt], indices: Array(repeating: 1, count: 4096))
        XCTAssertTrue(try BlockFill.changes(in: source, edit: RegionEdit(selection: selection, state: glass)).isEmpty)
        XCTAssertTrue(try BlockFill.changes(in: source, edit: RegionEdit(selection: selection, state: glass, matching: stone)).isEmpty)
        let duplicates = column(palette: [stone, stone], indices: (0..<4096).map { UInt16($0 % 2) })
        XCTAssertTrue(try BlockFill.changes(in: duplicates, edit: RegionEdit(selection: selection, state: stone)).isEmpty)
    }

    func testRegistryChecksOnlyUsedTransitionsAndPreservesExistingForeignProperties() throws {
        let old = BlockState(name: "minecraft:oak_log", properties: ["axis": "y", "example:variant": "keep"])
        let changed = BlockState(name: old.name, properties: ["axis": "x", "example:variant": "keep"])
        let invalid = BlockState(name: old.name, properties: ["axis": "diagonal", "example:variant": "keep"])
        let registry = try JavaBlockRegistry.schema(dataVersion: 3955)
        let source = column(palette: [old, stone], indices: Array(repeating: 0, count: 4096))
        XCTAssertTrue(
            try BlockFill.changes(
                in: source, edit: RegionEdit(selection: selection, state: invalid, matching: stone),
                blockRegistry: registry
            ).isEmpty)
        let result = try XCTUnwrap(
            BlockFill.changes(
                in: source,
                edit: RegionEdit(selection: selection, state: changed), blockRegistry: registry
            ).first)
        XCTAssertEqual(result.changedCells.count, 4096)
        XCTAssertEqual(result.page.palette, [changed])
        XCTAssertThrowsError(try BlockFill.changes(in: source, edit: RegionEdit(selection: selection, state: invalid), blockRegistry: registry))
        let mixed = column(palette: [old, stone], indices: (0..<4096).map { UInt16($0 % 2) })
        XCTAssertThrowsError(try BlockFill.changes(in: mixed, edit: RegionEdit(selection: selection, state: changed), blockRegistry: registry))
        XCTAssertEqual(mixed.sections[-1]?.palette, [old, stone])
    }

    func testPartialSectionsDoNotChangeCellsOutsideTheSelection() throws {
        let source = column(palette: [stone], indices: Array(repeating: 0, count: 4096))
        let upper = BlockPosition(x: selection.upper.x, y: selection.upper.y - 1, z: selection.upper.z)
        let result = try XCTUnwrap(
            BlockFill.changes(
                in: source,
                edit: RegionEdit(selection: BlockSelection(selection.lower, upper), state: glass)
            ).first)
        XCTAssertEqual(result.changedCells, Set(0..<3840))
        for i in 3840..<4096 { XCTAssertEqual(result.page.palette[Int(result.page.indices[i])], stone) }
    }

    func testFullPaletteReplacementKeepsEveryOtherState() throws {
        let palette = (0..<4096).map { BlockState(name: "example:block_\($0)", properties: ["foreign": "keep"]) }
        let source = column(palette: palette, indices: (0..<4096).map { UInt16($0) })
        let result = try XCTUnwrap(
            BlockFill.changes(
                in: source,
                edit: RegionEdit(selection: selection, state: glass, matching: palette[4095])
            ).first)
        XCTAssertEqual(result.changedCells, [4095])
        XCTAssertEqual(result.page.indices, source.sections[-1]?.indices)
        for i in 0..<4096 { XCTAssertEqual(result.page.palette[Int(result.page.indices[i])], i == 4095 ? glass : palette[i]) }
    }

    func testWholeSectionHeightAndNBTConditionsRemainSpecificToEachCell() throws {
        let points = [selection.lower, BlockPosition(x: -16, y: -1, z: 32), BlockPosition(x: -15, y: -1, z: 32)]
        let fields: [NBT] = [.byte(7), .byte(7), .int(7)]
        let objects = zip(points, fields).map { p, value in BlockEntity(position: p, data: .compound(["Typed": value])) }
        let source = column(palette: [stone], indices: Array(repeating: 0, count: 4096), objects: objects)
        let rule = BlockPredicate.all([.height(-8 ... -1), .nbt(NBTPath(components: [.key("Typed")]), .byte(7))])
        let result = try XCTUnwrap(
            BlockFill.changes(
                in: source,
                edit: RegionEdit(selection: selection, state: glass, predicate: rule)
            ).first)
        XCTAssertEqual(result.changedCells, [3840])
        XCTAssertEqual(result.removedObjects, [points[1]])
        XCTAssertEqual(source.blockEntities, objects)
    }
}
