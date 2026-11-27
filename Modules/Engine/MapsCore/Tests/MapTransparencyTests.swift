import Assets
import Formats
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

final class MapTransparencyTests: XCTestCase {
    func testCachedLayersUseLinearColorAndReuseTheCompletedImage() throws {
        let cache = MapTileCache()
        let scenes: [([[UInt8]], [UInt8])] = [
            ([[255, 255, 255, 128], [0, 0, 0, 255]], [188, 188, 188, 255]),
            ([[0, 0, 255, 128], [255, 0, 0, 128], [0, 0, 0, 255]], [137, 0, 188, 255]),
            ([[0, 0, 255, 128], [255, 0, 0, 128]], [156, 0, 213, 192]),
            ([[80, 130, 180, 0], [64, 92, 128, 255]], [64, 92, 128, 255]),
        ]
        for (colors, expected) in scenes {
            let layers = colors.map { color in
                cache.texture(.init(width: 16, height: 16, pixels: Array(repeating: color, count: 256).flatMap { $0 }))
            }
            let before = cache.statistics
            let first = try cache.texture(layers)
            let second = try cache.texture(layers)
            XCTAssertEqual(first.image.pixels, Array(repeating: expected, count: 256).flatMap { $0 })
            XCTAssertEqual(first.identity, second.identity)
            XCTAssertEqual(cache.statistics.composites, before.composites + 1)
            XCTAssertEqual(cache.statistics.hits, before.hits + 1)
        }
    }

    func testProjectionAndSliceMatchCachedTilesInEveryDirectionAndScale() throws {
        let origin = BlockPosition(x: -1, y: -1, z: -1)
        let states = try ["blue_stained_glass", "red_stained_glass", "stone"].map(BlockCatalog.resolve)
        for alpha in [UInt8(128), UInt8(254)] {
            let colors: [[UInt8]] = [[0, 0, 255, alpha], [255, 0, 0, 128], [0, 0, 0, 255]]
            let names = ["blue_stained_glass", "red_stained_glass", "stone"]
            let materials = MaterialLibrary(
                textures: zip(names, colors).map { .init(name: $0.0, rgba: Array(repeating: $0.1, count: 256).flatMap { $0 }) },
                layers: ["blue_stained_glass": 0, "red_stained_glass": 1, "stone": 2])
            for direction in OrthographicProjection.allCases {
                var size = SIMD3<Int>(repeating: 1)
                size[direction.depthAxis] = 3
                let bounds = BlockSelection(origin, .init(x: origin.x + size.x - 1, y: origin.y + size.y - 1, z: origin.z + size.z - 1))
                let projection = MapGeometry(bounds: bounds, projection: direction, mode: .projection, plane: 0)
                var indices = [UInt32](repeating: 0, count: 3)
                for depth in 0..<3 {
                    let point = projection.position(x: 0, y: 0, depth: depth)
                    let index = point.x - origin.x + (point.z - origin.z) * size.x + (point.y - origin.y) * size.x * size.z
                    indices[index] = UInt32(depth)
                }
                let value = BlockClipboard(dataVersion: 3955, size: size, palette: states, indices: indices, objects: [])
                let columns = try ClipboardColumns.build(value, at: origin)
                let front = projection.position(x: 0, y: 0, depth: 0)
                let plane = [front.x, front.y, front.z][direction.depthAxis]
                for mode in [MapMode.projection, .slice] {
                    let geometry = MapGeometry(bounds: bounds, projection: direction, mode: mode, plane: plane)
                    let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
                    let cache = MapTileCache()
                    let grid = try XCTUnwrap(MapTextureGrid.build(map, geometry: geometry, columns: columns, materials: materials, cache: cache, check: {}))
                    let id = try XCTUnwrap(grid.indices.first.flatMap { $0 > 0 ? $0 : nil })
                    let expected = grid.tiles[Int(id) - 1].pixels
                    if mode == .projection {
                        XCTAssertGreaterThan(expected[0], 0)
                        XCTAssertGreaterThan(expected[2], 0)
                        XCTAssertEqual(expected[3], 255)
                    }
                    for scale in [1, 8, 16, 32] {
                        let actual = [UInt8](try MapTextureRaster.build(map, geometry: geometry, columns: columns, materials: materials, scale: scale))
                        let pixel = Array(expected.prefix(4))
                        XCTAssertEqual(actual, Array(repeating: pixel, count: scale * scale).flatMap { $0 }, "\(direction), \(mode), \(alpha), scale \(scale)")
                    }
                }
            }
        }
    }
}
