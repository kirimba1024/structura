import MapsCore
import Meshing
import TestSupport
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

    private func settings(_ operation: BrushOperation, amount: Int = 1, target: Int = 72, mode: TerrainLevelMode = .both) -> TerrainBrushSettings {
        TerrainBrushSettings(operation: operation, amount: amount, targetY: target, levelMode: mode, fill: nil, moveWithTerrain: false)
    }

    private func ground(_ heights: [Int]) -> BlockClipboard {
        let size = SIMD3(heights.count, 10, 1)
        var indices = [UInt32](repeating: 0, count: size.x * size.y)
        for (x, height) in heights.enumerated() { for y in 0...height { indices[x + y * size.x] = y == height ? 2 : 1 } }
        return BlockClipboard(dataVersion: 3955, size: size, palette: [BlockState.air, dirt, grass], indices: indices, objects: [])
    }
}
