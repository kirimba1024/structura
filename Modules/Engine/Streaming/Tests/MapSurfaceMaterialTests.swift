import Assets
import Document
import Foundation
import MapsCore
import Meshing
import Streaming
import WorldModel
import XCTest

final class MapSurfaceMaterialTests: XCTestCase {
    func testRefusedTerrainCatalogDoesNotEnterTheCacheAndCanRetry() throws {
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.init(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 1)
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 15, y: 15, z: 15)), projection: .top, mode: .surface, plane: 0)
        let cache = MapSurfaceCache()
        let refused = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Surface cache catalog refused")))
        XCTAssertThrowsError(try cache.build(geometry, columns: [address: column], view: DocumentView(), materials: refused, check: {})) { error in
            XCTAssertTrue(error.localizedDescription.contains("Surface cache catalog refused"))
        }
        XCTAssertEqual(cache.statistics.entries, 0)
        XCTAssertEqual(cache.statistics.builds, 0)
        let result = try cache.build(
            geometry, columns: [address: column], view: DocumentView(), materials: MaterialLibrary(textures: [], layers: [:]), check: {})
        XCTAssertEqual(result.known?.first, 255)
        XCTAssertEqual(cache.statistics.entries, 1)
    }

    func testMaterialChangesRebuildSurfacesAndEquivalentMaterialsReuseThem() throws {
        let address = ColumnAddress(x: 0, z: 0)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [stone], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 1)
        let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)), projection: .top, mode: .surface, plane: 0)
        let cache = MapSurfaceCache()
        var pixels: [Data] = []
        for color in [SIMD4<UInt8>(255, 0, 0, 255), SIMD4<UInt8>(0, 255, 0, 255), SIMD4<UInt8>(0, 255, 0, 255)] {
            let materials = MaterialLibrary(
                textures: [TexturePixels(name: "stone", rgba: Array(repeating: [color.x, color.y, color.z, color.w], count: 256).flatMap { $0 })],
                layers: ["stone": 0])
            let expected = try MapProjectionRaster.build(geometry, columns: [address: column], materials: materials)
            let actual = try cache.build(geometry, columns: [address: column], view: DocumentView(), materials: materials, check: {})
            XCTAssertEqual(actual.pixels, expected.pixels)
            XCTAssertEqual(actual.depths, expected.depths)
            pixels.append(actual.pixels)
        }
        XCTAssertNotEqual(pixels[0], pixels[1])
        XCTAssertEqual(pixels[1], pixels[2])
        XCTAssertEqual(cache.statistics.builds, 2)
        XCTAssertEqual(cache.statistics.hits, 1)
    }
}
