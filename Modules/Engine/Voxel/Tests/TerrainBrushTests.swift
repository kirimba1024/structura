import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class TerrainBrushTests: XCTestCase {
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    private let grass = BlockState(name: "minecraft:grass_block", properties: ["snowy": "false"])

    func testRaiseRepeatingFootprintChangesEachColumnOnceAndKeepsSurface() throws {
        let source = ground([3, 3, 3])
        let region = source.selection(at: .init(x: -2, y: 67, z: 5))
        let footprint = Set([SIMD2(-2, 5), SIMD2(-1, 5), SIMD2(0, 5), SIMD2(-2, 5)])
        let result = try TerrainBrush.build(source, region: region, footprint: footprint, settings: settings(.raise, amount: 2), guide: nil)
        XCTAssertEqual(result.columns, 3)
        XCTAssertEqual(result.added, 6)
        XCTAssertEqual(result.changed, 3)
        XCTAssertEqual(result.minimumDelta, 2)
        XCTAssertEqual(result.maximumDelta, 2)
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual(result.origin?.y, 70)
        for x in 0..<3 {
            XCTAssertEqual(value.state(.init(x: x, y: 0, z: 0)), dirt)
            XCTAssertEqual(value.state(.init(x: x, y: 1, z: 0)), dirt)
            XCTAssertEqual(value.state(.init(x: x, y: 2, z: 0)), grass)
        }
    }

    func testLevelHasIntegerTargetAndCutFillModes() throws {
        let source = ground([3, 5, 7])
        let region = source.selection(at: .init(x: 0, y: 67, z: 0))
        let footprint = Set((0..<3).map { SIMD2($0, 0) })
        let both = try TerrainBrush.build(source, region: region, footprint: footprint, settings: settings(.level, target: 72), guide: nil)
        XCTAssertEqual(both.columns, 2)
        XCTAssertEqual(both.minimumDelta, -2)
        XCTAssertEqual(both.maximumDelta, 2)
        let cut = try TerrainBrush.build(source, region: region, footprint: footprint, settings: settings(.level, target: 72, mode: .cut), guide: nil)
        XCTAssertEqual(cut.columns, 1)
        XCTAssertEqual(cut.added, 0)
        XCTAssertEqual(cut.removed, 2)
        let fill = try TerrainBrush.build(source, region: region, footprint: footprint, settings: settings(.level, target: 72, mode: .fill), guide: nil)
        XCTAssertEqual(fill.columns, 1)
        XCTAssertEqual(fill.added, 2)
        XCTAssertEqual(fill.removed, 0)
    }

    func testLoweringIgnoresNonTerrainFillInTheForecastAndTheStroke() throws {
        let source = ground([4, 4])
        let region = source.selection(at: .zero)
        let anchor = BlockPosition(x: 0, y: 4, z: 0)
        let footprint: Set<SIMD2<Int>> = [SIMD2(0, 0)]
        let columns = try ClipboardColumns.build(source)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let operations: [(TerrainOperation, TerrainLevelMode)] = [(.lower, .both), (.level, .cut), (.level, .both), (.raise, .both)]
        for (operation, mode) in operations {
            let settings = TerrainBrushSettings(operation: operation, amount: 1, targetY: 3, levelMode: mode, fill: glass, moveWithTerrain: false)
            if operation == .raise {
                XCTAssertThrowsError(try TerrainBrush.build(source, region: region, footprint: footprint, settings: settings, guide: nil, anchor: anchor))
                XCTAssertThrowsError(
                    try TerrainBrush.heightTargets(in: columns, region: region, footprint: footprint, settings: settings, guide: nil, anchor: anchor))
            } else {
                let result = try TerrainBrush.build(source, region: region, footprint: footprint, settings: settings, guide: nil, anchor: anchor)
                let heights = try TerrainBrush.heightTargets(in: columns, region: region, footprint: footprint, settings: settings, guide: nil, anchor: anchor)
                XCTAssertEqual(result.columns, 1)
                XCTAssertEqual(result.minimumDelta, -1)
                XCTAssertEqual(heights?.first?.target, 3)
            }
        }
    }

    func testCaveUnknownCoverAndBlockDataSkipWholeColumns() throws {
        let base = ground([4, 4, 4, 4])
        let size = base.size
        var palette = base.palette
        palette.append(BlockState(name: "minecraft:oak_planks", properties: [:]))
        var indices = base.indices
        indices[0 + 0 * size.x + 2 * size.x] = 0
        indices[1 + 0 * size.x + 6 * size.x] = 3
        indices[2 + 0 * size.x + 8 * size.x] = BlockClipboard.omitted
        let object = BlockEntity(position: .init(x: 3, y: 1, z: 0), data: .compound(["id": .string("mod:buried_machine")]))
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [object])
        let region = source.selection(at: .init(x: 0, y: 67, z: 0))
        let result = try TerrainBrush.build(
            source, region: region, footprint: Set((0..<4).map { SIMD2($0, 0) }), settings: settings(.lower, amount: 3), guide: nil)
        XCTAssertNil(result.value)
        XCTAssertEqual(result.skipped, 4)
        XCTAssertEqual(result.added + result.removed + result.changed, 0)
    }

    func testDimensionLimitSkipsWholeColumnWhileWaterAllowsTheOther() throws {
        let base = ground([8, 4])
        let size = base.size
        var palette = base.palette
        palette.append(BlockState(name: "minecraft:water", properties: [:]))
        var indices = base.indices
        indices[1 + 5 * size.x] = 3
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [])
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .init(x: 0, y: 0, z: 0)), footprint: [SIMD2(0, 0), SIMD2(1, 0)], settings: settings(.raise, amount: 3),
            guide: nil)
        XCTAssertEqual(result.columns, 1)
        XCTAssertEqual(result.skipped, 1)
        let value = try XCTUnwrap(result.value)
        let origin = try XCTUnwrap(result.origin)
        XCTAssertEqual(origin.x, 1)
        XCTAssertEqual(value.size.x, 1)
        XCTAssertEqual(value.state(BlockPosition(x: 1, y: 7, z: 0) - origin), grass)
    }

    func testPlantsAndPassengersRemainSupportedWhenLoweringTerrain() throws {
        let base = ground([4, 4])
        let size = base.size
        var palette = base.palette
        palette.append(BlockState(name: "minecraft:dandelion", properties: [:]))
        var indices = base.indices
        indices[5 * size.x] = 3
        let root = NBT.compound([
            "id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(0.5), .double(8), .double(0.5)]),
            "Passengers": .list(type: 10, [.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(1.5), .double(5), .double(0.5)])])]),
        ])
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [], entities: [root])
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .init(x: 0, y: 0, z: 0)), footprint: [SIMD2(0, 0), SIMD2(1, 0)], settings: settings(.lower), guide: nil)
        XCTAssertNil(result.value)
        XCTAssertEqual(result.skipped, 2)
    }

    func testCachedTargetsMatchTerrainBuildForAllOperations() throws {
        let origin = BlockPosition(x: 14, y: 58, z: 14)
        let region = BlockSelection(origin, .init(x: 18, y: 72, z: 18))
        let peak = SIMD2(15, 15)
        let pit = SIMD2(17, 17)
        let value = previewGround(region, peak: peak, pit: pit)
        let columns = try ClipboardColumns.build(value, at: origin)
        let footprint: Set<SIMD2<Int>> = [peak, pit]
        let source = try ClipboardCapture.read(region, columns: columns)
        let anchor = BlockPosition(x: 16, y: 64, z: 16)
        let scenarios: [(TerrainOperation, TerrainLevelMode, [SIMD2<Int>: Int])] = [
            (.raise, .both, [peak: 69, pit: 63]),
            (.lower, .both, [peak: 65, pit: 59]),
            (.level, .both, [peak: 64, pit: 64]),
            (.level, .cut, [peak: 64]),
            (.level, .fill, [pit: 64]),
            (.smooth, .both, [peak: 65, pit: 63]),
        ]
        for (operation, mode, expected) in scenarios {
            let options = settings(operation, amount: 2, target: 64, mode: mode)
            let changes = try XCTUnwrap(
                TerrainBrush.heightTargets(
                    in: columns, region: region, footprint: footprint, settings: options, guide: nil, anchor: anchor))
            let exact = try TerrainBrush.build(
                source, region: region, footprint: footprint, settings: options, guide: nil, anchor: anchor)
            let value = try XCTUnwrap(exact.value)
            let base = try XCTUnwrap(exact.origin)
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: changes.map { ($0.column, $0.target) }), expected, operation.rawValue)
            XCTAssertEqual(exact.columns, expected.count)
            for change in changes {
                XCTAssertEqual(change.before, change.column == peak ? 67 : 61)
                let position = BlockPosition(x: change.column.x, y: change.target, z: change.column.y)
                XCTAssertEqual(value.state(position - base), grass)
            }
        }
        XCTAssertEqual(
            try TerrainBrush.heightTargets(
                in: columns, region: region, footprint: [SIMD2(anchor.x, anchor.z)], settings: settings(.level, target: anchor.y),
                guide: nil, anchor: anchor), [])
        var incomplete = columns
        incomplete.removeValue(forKey: .init(x: 1, z: 1))
        XCTAssertNil(
            try TerrainBrush.heightTargets(
                in: incomplete, region: region, footprint: footprint, settings: settings(.smooth), guide: nil, anchor: anchor))
    }

    func testCachedTargetsKeepTheFirstLayerAfterDraggingBeyondItsChunk() throws {
        let origin = BlockPosition(x: -33, y: -64, z: -4)
        let size = SIMD3(64, 26, 3)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z {
            for x in 0..<size.x {
                let floor = x == 62 ? 5 : 4
                for y in 0...floor { indices[x + z * size.x + y * size.x * size.z] = y == floor ? 2 : 1 }
                for y in 12...15 { indices[x + z * size.x + y * size.x * size.z] = y == 15 ? 2 : 1 }
            }
        }
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: [.air, dirt, grass], indices: indices, objects: [])
        let whole = source.selection(at: origin)
        let loaded = try ClipboardColumns.build(source, at: origin)
        let stamp = BlockSelection(.init(x: 24, y: whole.lower.y, z: -4), whole.upper)
        let first = BlockPosition(x: -33, y: -60, z: -3)
        let column = SIMD2(29, -3)
        let tool = settings(.raise, amount: 2)
        let projected = try XCTUnwrap(
            TerrainBrush.heightTargets(in: loaded, region: stamp, footprint: [column], settings: tool, guide: nil, anchor: first))
        let ground = try XCTUnwrap(projected.first)
        XCTAssertEqual(projected.count, 1)
        XCTAssertEqual(ground.column, column)
        XCTAssertEqual(ground.before, -59)
        XCTAssertEqual(ground.target, -57)
        let exact = try TerrainBrush.build(source, region: whole, footprint: [column], settings: tool, guide: nil, anchor: first)
        let value = try XCTUnwrap(exact.value)
        let base = try XCTUnwrap(exact.origin)
        XCTAssertEqual(value.state(BlockPosition(x: column.x, y: ground.target, z: column.y) - base), grass)

        let roof = BlockPosition(x: column.x, y: -49, z: column.y)
        let otherLayer = try XCTUnwrap(
            TerrainBrush.heightTargets(in: loaded, region: stamp, footprint: [column], settings: tool, guide: nil, anchor: roof))
        XCTAssertEqual(otherLayer.first?.target, -47)

        var noFirstChunk = loaded
        noFirstChunk.removeValue(forKey: first.column)
        XCTAssertNil(try TerrainBrush.heightTargets(in: noFirstChunk, region: stamp, footprint: [column], settings: tool, guide: nil, anchor: first))
    }

    func testCachedTargetsDeclineTallStampsBeyondThePreviewCellBudget() throws {
        let width = BrushSettings.widthRange.upperBound
        let anchor = BlockPosition(x: 0, y: 15, z: 0)
        let withinBudget = BlockSelection(.zero, .init(x: width - 1, y: 431, z: width - 1))
        let overBudget = BlockSelection(.zero, .init(x: width - 1, y: 432, z: width - 1))
        let page = SectionPage(y: 0, palette: [dirt], indices: [UInt16](repeating: 0, count: 4096))
        let columns = Dictionary(
            uniqueKeysWithValues: withinBudget.columns.map { address in
                (address, ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0))
            })
        let targets = try TerrainBrush.heightTargets(
            in: columns, region: withinBudget, footprint: [SIMD2(0, 0)], settings: settings(.raise), guide: nil, anchor: anchor)
        XCTAssertEqual(targets?.first?.target, 16)
        XCTAssertNil(
            try TerrainBrush.heightTargets(
                in: columns, region: overBudget, footprint: [SIMD2(0, 0)], settings: settings(.raise), guide: nil, anchor: anchor))
    }

    private func previewGround(_ region: BlockSelection, peak: SIMD2<Int>, pit: SIMD2<Int>) -> BlockClipboard {
        let size = region.dimensions
        var indices = [UInt32](repeating: 0, count: region.volume)
        for z in 0..<size.z {
            for x in 0..<size.x {
                let column = SIMD2(x + region.lower.x, z + region.lower.z)
                let top = (column == peak ? 67 : column == pit ? 61 : 64) - region.lower.y
                for y in 0...top {
                    indices[x + z * size.x + y * size.x * size.z] = y == top ? 2 : 1
                }
            }
        }
        return BlockClipboard(dataVersion: 3955, size: size, palette: [.air, dirt, grass], indices: indices, objects: [])
    }

    private func settings(_ operation: TerrainOperation, amount: Int = 1, target: Int = 72, mode: TerrainLevelMode = .both) -> TerrainBrushSettings {
        TerrainBrushSettings(operation: operation, amount: amount, targetY: target, levelMode: mode, fill: nil, moveWithTerrain: false)
    }

    private func ground(_ heights: [Int]) -> BlockClipboard {
        let size = SIMD3(heights.count, 10, 1)
        var indices = [UInt32](repeating: 0, count: size.x * size.y)
        for (x, height) in heights.enumerated() { for y in 0...height { indices[x + y * size.x] = y == height ? 2 : 1 } }
        return BlockClipboard(dataVersion: 3955, size: size, palette: [BlockState.air, dirt, grass], indices: indices, objects: [])
    }
}
