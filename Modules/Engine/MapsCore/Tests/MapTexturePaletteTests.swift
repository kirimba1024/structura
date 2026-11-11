import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class MapTexturePaletteTests: XCTestCase {
    func testProjectionCompositesPartialOpaqueShapesOverGroundBeyondEightLayers() throws {
        let materials = try TestResources.materials()
        let cache = MapTileCache()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        for name in ["oak_fence", "cobblestone_wall", "glass_pane", "torch", "lantern", "oak_stairs"] {
            let shape = try BlockCatalog.resolve("minecraft:" + name)
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(1, 11, 1), palette: [stone, shape], indices: [0] + Array(repeating: 1, count: 10), objects: [])
            let columns = try ClipboardColumns.build(value)
            let geometry = MapGeometry(bounds: value.selection(at: .zero), projection: .top, mode: .projection, plane: 10)
            let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
            let grid = try XCTUnwrap(MapTextureGrid.build(map, geometry: geometry, columns: columns, materials: materials, cache: cache, check: {}))
            let image = try XCTUnwrap(grid.indices.first.flatMap { $0 > 0 ? grid.tiles[Int($0) - 1] : nil })
            let expected = try cache.tile(
                Array(repeating: MapTileKey(state: shape, biome: "minecraft:plains"), count: 10) + [MapTileKey(state: stone, biome: "minecraft:plains")],
                projection: .top, materials: materials)
            XCTAssertEqual(image.pixels, expected.pixels, name)
            XCTAssertTrue(stride(from: 3, to: image.pixels.count, by: 4).allSatisfy { image.pixels[$0] == 255 }, name)
        }
    }

    func testNumericTextureIDsMatchTexturedFacesAcrossAxesAndBiomes() throws {
        let materials = try TestResources.materials()
        let palette = ["stone", "grass_block", "oak_leaves", "water"].map { BlockState(name: "minecraft:" + $0, properties: [:]) }
        let page = SectionPage(y: 0, palette: palette, indices: (0..<4096).map { UInt16($0 % 4) })
        let biomes = BiomePage(palette: ["minecraft:plains", "minecraft:swamp"], indices: (0..<64).map { UInt16($0 % 2) })
        let address = ColumnAddress(x: -1, z: 0)
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0, biomes: [0: biomes])
        let columns = [address: column]
        let cache = MapTileCache()
        let bounds = BlockSelection(.init(x: -16, y: 0, z: 0), .init(x: -1, y: 15, z: 15))
        for direction in OrthographicProjection.allCases {
            let geometry = MapGeometry(bounds: bounds, projection: direction, mode: .slice, plane: direction.depthAxis == 0 ? -8 : 8)
            let raster = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
            let grid = try XCTUnwrap(MapTextureGrid.build(raster, geometry: geometry, columns: columns, materials: materials, cache: cache, check: {}))
            XCTAssertTrue(grid.indices.contains(where: { $0 > 0 }))
            for y in 0..<geometry.height {
                for x in 0..<geometry.width {
                    let i = x + y * geometry.width
                    guard raster.depths[i] >= 0 else { continue }
                    let point = geometry.position(x: x, y: y, depth: Int(raster.depths[i]))
                    let state = page.state(point.x & 15, point.y & 15, point.z & 15)
                    let covered =
                        direction.depthAxis != 1 && FluidKind.of(state) > 0 && point.y < 15
                        && FluidKind.of(state) == FluidKind.of(page.state(point.x & 15, point.y + 1, point.z & 15))
                    let expected = try cache.tile(
                        [MapTileKey(state: state, biome: biomes.name(point.x, point.y, point.z), coveredFluid: covered)], projection: direction,
                        materials: materials)
                    XCTAssertGreaterThan(grid.indices[i], 0)
                    XCTAssertEqual(grid.tiles[Int(grid.indices[i]) - 1].pixels, expected.pixels)
                }
            }
        }
    }
}
