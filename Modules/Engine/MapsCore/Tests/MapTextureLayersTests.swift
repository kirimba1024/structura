import Assets
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class MapTextureLayersTests: XCTestCase {
    func testAlphaTerminationMatchesRoundedCompositeForEveryPrefix() throws {
        let cache = MapTileCache()
        let materials = MaterialLibrary(textures: [], layers: [:])
        var builder = MapTextureBuilder(cache: cache, projection: .north, materials: materials)
        for base in [0, 1, 63, 127, 128, 200, 253, 254, 255] {
            var layers = MapTextureLayers()
            var textures: [MapTileCache.Texture] = []
            for depth in 0..<16 {
                let pixels = (0..<256).flatMap { i -> [UInt8] in
                    [UInt8((i + depth * 17) % 256), 80, 170, UInt8((base + i % 5) % 256)]
                }
                let image = RasterImage(width: 16, height: 16, pixels: pixels)
                textures.append(cache.texture(image))
                let complete = layers.append(builder.index(image), builder: builder)
                let expected = try cache.texture(textures)
                XCTAssertEqual(complete, expected.opaque, "alpha \(base), prefix \(depth+1)")
                let index = try builder.composite(layers.indices)
                XCTAssertEqual(builder.image(index).pixels, expected.image.pixels)
                if complete { break }
            }
        }
    }

    func testDeepPartialModelsBuildOnlyTheCompletedComposite() throws {
        let materials = try TestResources.materials()
        let stone = try BlockCatalog.resolve("stone")
        let fence = try BlockCatalog.resolve("oak_fence")
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 17, 1), palette: [stone, fence],
            indices: [0] + Array(repeating: 1, count: 16), objects: [])
        let columns = try ClipboardColumns.build(value)
        let cache = MapTileCache()
        let geometry = MapGeometry(bounds: value.selection(at: .zero), projection: .top, mode: .projection, plane: 16)
        let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        let grid = try XCTUnwrap(MapTextureGrid.build(map, geometry: geometry, columns: columns, materials: materials, cache: cache, check: {}))
        XCTAssertEqual(cache.statistics.blocks, 2)
        XCTAssertEqual(cache.statistics.composites, 1)
        let expected = try MapTileCache().tile(
            Array(repeating: MapTileKey(state: fence, biome: "minecraft:plains"), count: 16)
                + [MapTileKey(state: stone, biome: "minecraft:plains")], projection: .top, materials: materials)
        XCTAssertEqual(grid.tiles[Int(grid.indices[0]) - 1].pixels, expected.pixels)
    }

    func testAllDirectionsMatchPrefixCompositingAcrossChunksWithNBTAndUnknown() throws {
        let materials = try TestResources.materials()
        let states = try ["stone", "oak_fence", "glass", "water[level=0]", "oak_leaves", "white_banner[rotation=0]", "red_banner[rotation=0]"].map(
            BlockCatalog.resolve)
        let size = SIMD3(20, 20, 20)
        let origin = BlockPosition(x: -17, y: -2, z: -17)
        let indices = (0..<8000).map { i -> UInt32 in
            let x = i % 20
            let z = i / 20 % 20
            let y = i / 400
            if x == 0 || y == 0 || z == 0 { return 0 }
            if x == 10 && z == 10 && y == 10 { return 5 }
            if x == 11 && z == 10 && y == 10 { return 6 }
            return UInt32(1 + (x + z + y) % 4)
        }
        let objects = [
            BlockEntity(
                position: .init(x: 10, y: 10, z: 10),
                data: .compound([
                    "id": .string("minecraft:banner"),
                    "patterns": .list(type: 10, [.compound(["color": .string("red"), "pattern": .string("minecraft:stripe_bottom")])]),
                ])),
            BlockEntity(
                position: .init(x: 11, y: 10, z: 10),
                data: .compound([
                    "id": .string("minecraft:banner"),
                    "patterns": .list(type: 10, [.compound(["color": .string("white"), "pattern": .string("minecraft:stripe_top")])]),
                ])),
        ]
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: states, indices: indices, objects: objects)
        var columns = try ClipboardColumns.build(value, at: origin)
        columns[ColumnAddress(x: -2, z: -2)] = nil
        for direction in OrthographicProjection.allCases {
            for mode in [MapMode.projection, .slice] {
                let geometry = MapGeometry(
                    bounds: value.selection(at: origin), projection: direction, mode: mode,
                    plane: Int(origin.vector[direction.depthAxis]) + 10, startsAtPlane: direction.depthAxis != 1)
                let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
                let grid = try XCTUnwrap(
                    MapTextureGrid.build(map, geometry: geometry, columns: columns, materials: materials, cache: MapTileCache(), check: {}))
                let cache = MapTileCache()
                for y in 0..<geometry.height {
                    for x in 0..<geometry.width {
                        let i = x + y * geometry.width
                        guard map.depths[i] >= 0 else {
                            XCTAssertEqual(grid.indices[i], 0)
                            continue
                        }
                        let expected = try reference(
                            at: SIMD2(x, y), start: Int(map.depths[i]), geometry: geometry, columns: columns, materials: materials, cache: cache)
                        let id = try XCTUnwrap(grid.indices[i] > 0 ? grid.indices[i] : nil)
                        XCTAssertEqual(grid.tiles[Int(id) - 1].pixels, expected.image.pixels, "\(direction) / \(mode) / \(x),\(y)")
                        if let ends = grid.ends { XCTAssertEqual(ends[i], expected.end) }
                    }
                }
            }
        }
    }

    private func reference(
        at pixel: SIMD2<Int>, start: Int, geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn],
        materials: MaterialLibrary, cache: MapTileCache
    ) throws -> (image: RasterImage, end: Int32) {
        var blocks: [MapTileKey] = []
        var end: Int32 = -1
        for depth in start..<geometry.depth {
            let point = geometry.position(x: pixel.x, y: pixel.y, depth: depth)
            guard let column = columns[point.column] else { break }
            let state = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
            if state.isOmitted { break }
            if state.isAir { continue }
            let above = BlockPosition(x: point.x, y: point.y + 1, z: point.z)
            let aboveState = column.sections[above.section]?.state(above.x & 15, above.y & 15, above.z & 15) ?? .air
            blocks.append(
                MapTileKey(
                    state: state, biome: column.biomes?[point.section]?.name(point.x, point.y, point.z) ?? "minecraft:plains",
                    coveredFluid: geometry.projection.depthAxis != 1 && FluidKind.of(state) > 0 && FluidKind.of(state) == FluidKind.of(aboveState),
                    object: column.blockEntities.first { $0.position == point }?.moved(to: .zero)))
            let texture = try cache.texture(blocks, projection: geometry.projection, materials: materials)
            if texture.opaque || geometry.mode == .slice {
                end = Int32(depth)
                break
            }
        }
        return (try cache.tile(blocks, projection: geometry.projection, materials: materials), end)
    }
}
