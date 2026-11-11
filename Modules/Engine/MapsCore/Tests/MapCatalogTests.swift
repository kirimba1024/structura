import Assets
import Formats
import Foundation
import MapsCore
import Meshing
import WorldModel
import XCTest

final class MapCatalogTests: XCTestCase {
    private var geometry: MapGeometry {
        MapGeometry(bounds: .init(.zero, .init(x: 15, y: 15, z: 15)), projection: .top, mode: .surface, plane: 0)
    }
    private var column: ChunkColumn {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        indices[8 * 256] = 2
        return ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [
                0: SectionPage(
                    y: 0, palette: [.air, .init(name: "minecraft:grass_block", properties: [:]), .init(name: "minecraft:snow", properties: [:])],
                    indices: indices)
            ],
            sourceBytes: 0, fingerprint: 0)
    }

    func testRefusedTerrainCatalogPropagatesBeforeAnOverviewChangesItsColorCache() {
        let materials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Terrain catalog refused")))
        XCTAssertThrowsError(try MapSurfaceRaster.build(geometry, columns: [column.address: column], materials: materials, check: {})) { error in
            XCTAssertTrue(error.localizedDescription.contains("Terrain catalog refused"))
        }
        var colors: [BlockState: UInt32] = [.air: 0]
        XCTAssertThrowsError(try MapOverviewColumn.build(column, materials: materials, colors: &colors)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Terrain catalog refused"))
        }
        XCTAssertEqual(colors, [.air: 0])
        XCTAssertThrowsError(
            try MapSurfaceRaster.build(geometry, columns: [column.address: column], materials: materials, check: { throw CancellationError() })
        ) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testSnowDefaultsReachTerrainHeightWhilePixelsAndClickDepthStayTheSame() throws {
        let original = try BlockCatalog.shared.get()
        var blocks = original.blocks
        let definition = try XCTUnwrap(blocks["minecraft:snow"])
        blocks["minecraft:snow"] = .init(defaults: ["layers": "8"], properties: definition.properties)
        let catalog = BlockCatalog(version: original.version, dataVersion: original.dataVersion, blocks: blocks)
        let normal = MaterialLibrary(textures: [], layers: [:])
        let changed = MaterialLibrary(textures: [], layers: [:], blockCatalog: .success(catalog))
        let old = try MapSurfaceRaster.build(geometry, columns: [column.address: column], materials: normal, check: {})
        let new = try MapSurfaceRaster.build(geometry, columns: [column.address: column], materials: changed, check: {})
        XCTAssertEqual(old.terrainHeights?.first, 0)
        XCTAssertEqual(new.terrainHeights?.first, 8)
        XCTAssertEqual(new.pixels, old.pixels)
        XCTAssertEqual(new.depths, old.depths)
        XCTAssertEqual(new.known, old.known)
        var colors: [BlockState: UInt32] = [:]
        XCTAssertEqual(try MapOverviewColumn.build(column, materials: changed, colors: &colors).terrainHeights, new.terrainHeights)
    }

    func testSliceDoesNotReadUnusedTerrainDefaults() throws {
        let materials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Unused terrain catalog")))
        let slice = MapGeometry(bounds: geometry.bounds, projection: .top, mode: .slice, plane: 0)
        let result = try MapSurfaceRaster.build(slice, columns: [column.address: column], materials: materials, check: {})
        XCTAssertNil(result.terrainHeights)
        XCTAssertEqual(result.known?.first, 255)
    }
}
