import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class CurrentTerrainTests: XCTestCase {
    private func source(trees: Bool) -> BlockClipboard {
        let size = SIMD3(8, 12, 5)
        let palette =
            [BlockState.air] + ["dirt", "grass_block", "oak_log", "oak_leaves", "pink_petals"].map { BlockState(name: "minecraft:" + $0, properties: [:]) }
        var indices = [UInt32](repeating: 0, count: 8 * 12 * 5)
        func set(_ x: Int, _ y: Int, _ z: Int, _ value: UInt32) { indices[x + z * 8 + y * 40] = value }
        for z in 0..<5 { for x in 0..<8 { for y in 0...2 { set(x, y, z, y == 2 ? 2 : 1) } } }
        if trees {
            for x in [2, 5] { for y in 3...5 { set(x, y, 2, 3) } }
            for x in 1...6 { for z in 1...3 { set(x, 6, z, 4) } }
        } else {
            for x in 1...6 { set(x, 3, 2, 5) }
        }
        return BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [])
    }

    private func applied(_ result: TerrainBrushResult, to source: BlockClipboard) throws -> BlockClipboard {
        let value = try XCTUnwrap(result.value)
        let origin = try XCTUnwrap(result.origin)
        var indices = source.indices
        var palette = source.palette
        for (index, id) in value.indices.enumerated() where id != BlockClipboard.omitted {
            let point =
                BlockPosition(x: index % value.size.x, y: index / (value.size.x * value.size.z), z: index / value.size.x % value.size.z)
                + SIMD3(origin.x, origin.y, origin.z)
            let state = value.palette[Int(id)]
            if !palette.contains(state) { palette.append(state) }
            indices[point.x + point.z * source.size.x + point.y * source.size.x * source.size.z] = UInt32(palette.firstIndex(of: state)!)
        }
        return BlockClipboard(dataVersion: source.dataVersion, size: source.size, palette: palette, indices: indices, objects: [])
    }

    func testAdjacentFlowersMoveIndependentlyAtTheBrushEdgeByDefault() throws {
        let source = source(trees: false)
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(2, 2)],
            settings: TerrainBrushSettings(operation: .raise, amount: 1, targetY: 0, levelMode: .both, fill: nil), guide: nil)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.columns, 1)
        let after = try applied(result, to: source)
        XCTAssertEqual(after.state(.init(x: 2, y: 4, z: 2))?.name, "minecraft:pink_petals")
        XCTAssertEqual(after.state(.init(x: 2, y: 3, z: 2))?.name, "minecraft:grass_block")
        XCTAssertEqual(after.state(.init(x: 3, y: 3, z: 2))?.name, "minecraft:pink_petals")
    }

    func testTouchingCrownsDoNotJoinAllTreesIntoOneImmovableForest() throws {
        let source = source(trees: true)
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(2, 2)],
            settings: TerrainBrushSettings(operation: .raise, amount: 1, targetY: 0, levelMode: .both, fill: nil), guide: nil)
        XCTAssertEqual(result.skipped, 0)
        let after = try applied(result, to: source)
        XCTAssertEqual(after.state(.init(x: 2, y: 3, z: 2))?.name, "minecraft:grass_block")
        XCTAssertEqual(after.state(.init(x: 2, y: 4, z: 2))?.name, "minecraft:oak_log")
        XCTAssertEqual(after.state(.init(x: 1, y: 7, z: 2))?.name, "minecraft:oak_leaves")
        XCTAssertEqual(after.state(.init(x: 5, y: 3, z: 2))?.name, "minecraft:oak_log")
        XCTAssertEqual(after.state(.init(x: 6, y: 6, z: 2))?.name, "minecraft:oak_leaves")
    }

    func testTerrainRayFindsGroundUnderTheCrown() async throws {
        let source = source(trees: true)
        let address = ColumnAddress(x: 0, z: 0)
        var indices = [UInt16](repeating: 0, count: 4096)
        for y in 0..<source.size.y {
            for z in 0..<source.size.z {
                for x in 0..<source.size.x {
                    indices[x + z * 16 + y * 256] = UInt16(source.indices[x + z * 8 + y * 40])
                }
            }
        }
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: source.palette, indices: indices)], sourceBytes: 0, fingerprint: 0)
        var ray = BlockRay(origin: SIMD3(2.5, 10, 2.5), direction: SIMD3(0, -1, 0))
        let crown = try await ray.pick { _ in column }
        XCTAssertEqual(crown?.y, 6)
        ray.terrain = true
        let ground = try await ray.pick { _ in column }
        XCTAssertEqual(ground?.y, 2)
    }
}
