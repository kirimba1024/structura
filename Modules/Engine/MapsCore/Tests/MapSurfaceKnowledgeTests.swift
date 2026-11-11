import Assets
import Formats
import Foundation
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

final class MapSurfaceKnowledgeTests: XCTestCase {
    func testSurfaceHistoryKeepsGroundThroughPartialModelsAndDeepCutouts() throws {
        let materials = try TestResources.java1211Materials()
        let cache = MapTileCache()
        let grass = try BlockCatalog.resolve("grass_block")
        for name in ["acacia_fence", "cobblestone_wall", "glass_pane", "torch", "lantern", "oak_stairs", "oak_leaves"] {
            let shape = try BlockCatalog.resolve(name)
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(1, 11, 1), palette: [grass, shape],
                indices: [0] + Array(repeating: 1, count: 10), objects: [])
            let columns = try ClipboardColumns.build(value)
            var colors: [BlockState: UInt32] = [:]
            let tiles = try columns.values.map { try MapOverviewColumn.build($0, materials: materials, colors: &colors, includeVolume: false) }
            let geometry = MapGeometry(bounds: value.selection(at: .zero), projection: .top, mode: .surface, plane: 0)
            let expected = try cache.tile(
                Array(repeating: MapTileKey(state: shape, biome: "minecraft:plains"), count: 10)
                    + [MapTileKey(state: grass, biome: "minecraft:plains")], projection: .top, materials: materials)
            for native in [false, true] {
                let frame = try MapHistoryRaster.build(tiles, geometry: geometry, materials: materials, check: {}, nativeTextures: native, cache: cache)
                let pixels: [UInt8]
                if native {
                    let grid = try XCTUnwrap(frame.textures)
                    pixels = grid.tiles[Int(try XCTUnwrap(grid.indices.first)) - 1].pixels
                } else {
                    pixels = Array(frame.pixels)
                }
                XCTAssertEqual(pixels.count, expected.pixels.count)
                XCTAssertEqual(zip(pixels, expected.pixels).filter { $0 != $1 }.count, 0, "\(name), native \(native)")
                XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 }, name)
                XCTAssertEqual(frame.depths, [0])
                XCTAssertEqual(frame.known, Data([255]))
            }
        }
    }

    func testSurfaceSamplesStopAtFullTopOcclusionAndKeepUnknownGroundUnknown() throws {
        let materials = try TestResources.java1211Materials()
        let grass = try BlockCatalog.resolve("grass_block")
        let stone = try BlockCatalog.resolve("stone")
        let fence = try BlockCatalog.resolve("acacia_fence")
        let glass = try BlockCatalog.resolve("glass")
        for (top, middle, expected) in [(stone, UInt32(1), [stone]), (glass, BlockClipboard.omitted, [glass])] {
            let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 3, 1), palette: [grass, fence, top], indices: [0, middle, 2], objects: [])
            let column = try XCTUnwrap(ClipboardColumns.build(value).values.first)
            var colors: [BlockState: UInt32] = [:]
            let tile = try MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
            XCTAssertEqual(tile.samples?[0].states, expected)
            let restored = try PropertyListDecoder().decode(MapOverviewColumn.self, from: PropertyListEncoder().encode(tile))
            XCTAssertEqual(restored.samples, tile.samples)
            let geometry = MapGeometry(bounds: value.selection(at: .zero), projection: .top, mode: .surface, plane: 0)
            let frame = try MapHistoryRaster.build([restored], geometry: geometry, materials: materials, check: {}, nativeTextures: true)
            let grid = try XCTUnwrap(frame.textures)
            let id = try XCTUnwrap(grid.indices.first)
            let image = grid.tiles[Int(id) - 1]
            XCTAssertEqual(image.pixels.count, 1024)
            XCTAssertEqual(stride(from: 3, to: image.pixels.count, by: 4).allSatisfy { image.pixels[$0] == 255 }, top == stone)
        }
    }

    private let materials = MaterialLibrary(
        textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(20), 180, 40, 255] })], layers: ["stone": 0])
    private let address = ColumnAddress(x: -1, z: -1)
    private let bounds = BlockSelection(.init(x: -16, y: -16, z: -16), .init(x: -1, y: 15, z: -1))

    private func tile() throws -> MapOverviewColumn {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var ground = [UInt16](repeating: 0, count: 4096)
        for z in 0..<16 { for x in 0..<16 { ground[x + z * 16] = 1 } }
        ground[1 + 16] = 0
        ground[15 + 15 * 16] = 0
        var upper = [UInt16](repeating: 0, count: 4096)
        for z in 0..<2 { for x in 0..<2 { upper[x + z * 16] = 1 } }
        upper[2] = 1
        upper[2 + 8 * 256] = 2
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [
                -1: SectionPage(y: -1, palette: [.air, stone], indices: ground),
                0: SectionPage(y: 0, palette: [.air, .omitted, stone], indices: upper),
            ], sourceBytes: 0, fingerprint: 0)
        var colors: [BlockState: UInt32] = [:]
        return try MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
    }

    func testHistoryPreservesUnknownRaysKnownEmptyAndExactHitsAfterEncoding() throws {
        let tile = try PropertyListDecoder().decode(MapOverviewColumn.self, from: PropertyListEncoder().encode(tile()))
        let geometry = MapGeometry(bounds: bounds, projection: .top, mode: .surface, plane: 0)
        for native in [false, true] {
            let frame = try MapHistoryRaster.build([tile], geometry: geometry, materials: materials, check: {}, nativeTextures: native)
            let known = try XCTUnwrap(frame.known)
            XCTAssertEqual(known.filter { $0 == 0 }.count, 4)
            for (x, z) in [(0, 0), (1, 1)] {
                XCTAssertEqual(known[x + z * 16], 0)
                XCTAssertNil(frame.exactPosition(x: (Double(x) + 0.5) / 16, z: (Double(z) + 0.5) / 16))
                let pixel = (x * frame.pixelScale + z * frame.pixelScale * frame.imageWidth) * 4
                XCTAssertEqual(Array(frame.pixels[pixel..<pixel + 4]), [0, 0, 0, 0])
            }
            XCTAssertEqual(known[255], 255)
            XCTAssertNil(frame.exactPosition(x: 15.5 / 16, z: 15.5 / 16))
            XCTAssertEqual(frame.exactPosition(x: 2.5 / 16, z: 0.5 / 16), .init(x: -14, y: 8, z: -16))
            if native {
                let textures = try XCTUnwrap(frame.textures)
                XCTAssertEqual(textures.indices[0], 0)
                XCTAssertGreaterThan(textures.indices[2], 0)
            }
        }
    }

    func testOverviewAveragesOnlyKnownSamplesAndLeavesEntirelyUnknownCellsUncovered() throws {
        for step in [2, 3] {
            let geometry = MapGeometry(bounds: bounds, projection: .top, mode: .surface, plane: 0, step: step)
            let frame = try MapHistoryRaster.build([tile()], geometry: geometry, materials: materials, check: {}, nativeTextures: true)
            XCTAssertTrue(frame.isApproximate)
            XCTAssertEqual(frame.known?.first, step == 2 ? 0 : 255)
            let expected: [UInt8]
            if step == 2 {
                expected = [0, 0, 0, 0]
            } else {
                let color = materials.averageColor(for: .init(name: "minecraft:stone", properties: [:]))
                expected = [color.x, color.y, color.z, 255]
            }
            XCTAssertEqual(Array(frame.pixels.prefix(4)), expected)
            XCTAssertNil(frame.exactPosition(x: 0.5, z: 0.5))
        }
    }
}
