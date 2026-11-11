import Assets
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

final class MapTextureNBTTests: XCTestCase {
    func testManyDifferentSignObjectsPreservePixelsDepthAndKnownCoverage() throws {
        let materials = try TestResources.java1211Materials()
        let state = try BlockCatalog.resolve("oak_wall_sign[facing=north,waterlogged=false]")
        let objects = (0..<512).map { index in
            BlockEntity(
                position: .init(x: index % 32, y: index / 32, z: 0),
                data: .compound([
                    "id": .string("minecraft:sign"),
                    "front_text": .compound([
                        "messages": .list(type: 8, [.string("{\"text\":\"Sign \(index)\"}"), .string(""), .string(""), .string("")]),
                        "has_glowing_text": .byte(0), "color": .string("black"),
                    ]), "mod:foreign": .long(Int64(index)),
                ]))
        }
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(32, 16, 1), palette: [state], indices: Array(repeating: 0, count: 512), objects: objects)
        let columns = try ClipboardColumns.build(value)
        for projection in [OrthographicProjection.north, .south] {
            let geometry = MapGeometry(bounds: value.selection(at: .zero), projection: projection, mode: .projection, plane: 0)
            let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
            let cache = MapTileCache()
            let grid = try XCTUnwrap(MapTextureGrid.build(map, geometry: geometry, columns: columns, materials: materials, cache: cache, check: {}))
            XCTAssertEqual(map.depths, Array(repeating: 0, count: 512))
            XCTAssertTrue(map.known?.allSatisfy { $0 != 0 } ?? true)
            XCTAssertEqual(cache.statistics.blocks, 512)
            for y in 0..<geometry.height {
                for x in 0..<geometry.width {
                    let point = geometry.position(x: x, y: y, depth: 0)
                    let object = objects[point.x + point.y * 32].moved(to: .zero)
                    let key = MapTileKey(state: state, biome: "minecraft:plains", object: object)
                    let reference = try MapTileCache().tile([key], projection: projection, materials: materials)
                    let index = Int(grid.indices[x + y * geometry.width])
                    XCTAssertGreaterThan(index, 0)
                    if index > 0 { XCTAssertEqual(grid.tiles[index - 1].pixels, reference.pixels) }
                }
            }
        }
        XCTAssertEqual(objects.first?.data["mod:foreign"], .long(0))
        XCTAssertEqual(objects.last?.data["mod:foreign"], .long(511))
    }
}
