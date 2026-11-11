import Assets
import Formats
import Meshing
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest

final class PreviewSurfaceContextTests: XCTestCase {
    func testCutoutKeepsExposedFrontsButUsesFinalBackCoverageAcrossAChunkSeam() throws {
        let materials = try TestResources.java1211Materials()
        let leaf = try BlockCatalog.resolve("minecraft:birch_leaves")
        let origin = BlockPosition(x: -1, y: 15, z: -1)
        let cutoutValue = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [leaf, .air], indices: [0, 1], objects: [])
        let cutout = try ClipboardColumns.build(cutoutValue, at: origin)
        let column = try XCTUnwrap(cutout[origin.column])
        let selected: Set<BlockPosition> = [origin]
        let exposed = TerrainMesher.build(column, neighbors: cutout, materials: materials, cells: selected, merge: false)
        for name in ["stone", "birch_leaves", "oak_slab[type=bottom,waterlogged=false]", "water[level=0]"] {
            let next = try BlockCatalog.resolve("minecraft:" + name)
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(2, 1, 1), palette: next == leaf ? [leaf] : [next, leaf], indices: next == leaf ? [0, 0] : [1, 0], objects: [])
            let after = try ClipboardColumns.build(value, at: origin)
            let expected = TerrainMesher.build(try XCTUnwrap(after[origin.column]), neighbors: after, materials: materials, cells: selected, merge: false)
            let actual = TerrainMesher.build(column, neighbors: cutout, materials: materials, cells: selected, merge: false, surfaceContext: after)
            func faces(_ packet: TerrainPacket, back: Bool) -> [[UInt32]] {
                packet.opaque.filter { ($0.surface & RenderTerrainBackFace != 0) == back && $0.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask == 1 }
                    .map { [$0.surface, $0.shape] }.sorted { $0.lexicographicallyPrecedes($1) }
            }
            XCTAssertEqual(faces(actual, back: true), faces(expected, back: true), name)
            XCTAssertEqual(faces(actual, back: false), faces(exposed, back: false), name)
            XCTAssertFalse(faces(actual, back: false).isEmpty, name)
        }
    }

    func testUnchangedSolidUsesFinalCornerOcclusionWithIndependentPaletteIDs() throws {
        let materials = try TestResources.java1211Materials()
        let stone = try BlockCatalog.resolve("minecraft:stone")
        let log = try BlockCatalog.resolve("minecraft:birch_log")
        let origin = BlockPosition(x: -1, y: 15, z: -1)
        var beforeIndices = [UInt32](repeating: 1, count: 8)
        beforeIndices[0] = 0
        var afterIndices = [UInt32](repeating: 0, count: 8)
        afterIndices[0] = 2
        afterIndices[7] = 1
        let before = try ClipboardColumns.build(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 2), palette: [stone, .air], indices: beforeIndices, objects: []), at: origin)
        let after = try ClipboardColumns.build(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 2), palette: [.air, log, stone], indices: afterIndices, objects: []), at: origin)
        let selected: Set<BlockPosition> = [origin]
        let column = try XCTUnwrap(before[origin.column])
        let initial = TerrainMesher.build(column, neighbors: before, materials: materials, cells: selected, merge: false)
        let expected = TerrainMesher.build(try XCTUnwrap(after[origin.column]), neighbors: after, materials: materials, cells: selected, merge: false)
        let actual = TerrainMesher.build(column, neighbors: before, materials: materials, cells: selected, merge: false, surfaceContext: after)
        func ambient(_ packet: TerrainPacket) throws -> UInt32 {
            try XCTUnwrap(packet.opaque.first { $0.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask == 3 }).surface >> RenderAmbientShift & 255
        }
        XCTAssertEqual(try ambient(initial), 0)
        XCTAssertNotEqual(try ambient(expected), 0)
        XCTAssertEqual(try ambient(actual), try ambient(expected))
    }
}
