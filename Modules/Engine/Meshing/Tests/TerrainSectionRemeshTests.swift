import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

final class TerrainSectionRemeshTests: XCTestCase {
    func testSignedCornerAndDeletedSectionMatchFullMeshesInBothHistoryDirections() throws {
        let materials = try TestResources.java1211Materials()
        let blocks = RenderBlockCache(materials: materials)
        let stone = try BlockCatalog.resolve("minecraft:stone")
        let glass = try BlockCatalog.resolve("minecraft:red_stained_glass")
        let water = try BlockCatalog.resolve("minecraft:water[level=0]")
        let corner = BlockPosition(x: -1, y: -1, z: -1)
        let display = corner.column.offset(1, 1)
        let cells: [BlockPosition: BlockState] = [
            corner: stone, .init(x: 0, y: -1, z: 0): glass, .init(x: 0, y: 0, z: 0): water,
            .init(x: 4, y: 32, z: 4): stone,
        ]
        var after = cells
        after[corner] = nil
        let beforeInput = MeshColumnsFixture.columns(cells, around: corner) { _ in 0 }
        let afterInput = MeshColumnsFixture.columns(after, around: corner) { _ in 0 }
        for address in [corner.column, display] {
            let original = try XCTUnwrap(beforeInput[address])
            let edited = try XCTUnwrap(afterInput[address])
            let first = TerrainMesher.build(original, neighbors: beforeInput, materials: materials)
            let expected = TerrainMesher.build(edited, neighbors: afterInput, materials: materials)
            let partial = TerrainMesher.remesh(
                edited, neighbors: afterInput, materials: materials, blocks: blocks,
                previous: original, previousNeighbors: beforeInput, reusing: first, check: {})
            verify(partial, expected)
            let restored = TerrainMesher.remesh(
                original, neighbors: beforeInput, materials: materials, blocks: blocks,
                previous: edited, previousNeighbors: afterInput, reusing: partial, check: {})
            verify(restored, first)
            XCTAssertLessThanOrEqual(partial.meshedSections, 2)
        }
    }

    func testNeighborSkyChangesPropagateToSectionsThatInheritLight() throws {
        let materials = try TestResources.java1211Materials()
        let stone = try BlockCatalog.resolve("minecraft:stone")
        let corner = BlockPosition(x: -1, y: -1, z: -1)
        let east = corner.column.offset(1, 0)
        let heights = [-32, -16, 0, 16, 64]
        let cells = Dictionary(uniqueKeysWithValues: heights.map { (BlockPosition(x: corner.x, y: $0, z: corner.z), stone) })
        var beforeInput = MeshColumnsFixture.columns(cells, around: corner)
        var source = try XCTUnwrap(beforeInput[east])
        let sky = Data(repeating: 0x22, count: 2048)
        source.light = [3: SavedLightSection(sky: sky, block: nil)]
        beforeInput[east] = source
        var changedSky = sky
        changedSky.replaceSubrange(0..<128, with: repeatElement(UInt8(0xbb), count: 128))
        source.light = [3: SavedLightSection(sky: changedSky, block: nil)]
        var afterInput = beforeInput
        afterInput[east] = source
        let column = try XCTUnwrap(beforeInput[corner.column])
        let original = TerrainMesher.build(column, neighbors: beforeInput, materials: materials)
        let expected = TerrainMesher.build(column, neighbors: afterInput, materials: materials)
        let partial = TerrainMesher.remesh(
            column, neighbors: afterInput, materials: materials, blocks: RenderBlockCache(materials: materials),
            previous: column, previousNeighbors: beforeInput, reusing: original, check: {})
        XCTAssertNotEqual(original.opaque, expected.opaque)
        XCTAssertEqual(partial.meshedSections, 4)
        verify(partial, expected)
    }

    private func verify(_ actual: TerrainPacket, _ expected: TerrainPacket, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(actual.hasSameRenderGeometry(as: expected), file: file, line: line)
        XCTAssertEqual(actual.issues, expected.issues, file: file, line: line)
        XCTAssertEqual(actual.approximateStates, expected.approximateStates, file: file, line: line)
    }
}
