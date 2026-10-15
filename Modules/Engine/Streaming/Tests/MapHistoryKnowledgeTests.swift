import Assets
import MapsCore
import Meshing
import Streaming
import WorldModel
import XCTest

final class MapHistoryKnowledgeTests: XCTestCase {
    private let address = ColumnAddress(x: 0, z: 0)
    private let materials = MaterialLibrary(
        textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(20), 180, 40, 255] })], layers: ["stone": 0])
    private var geometry: MapGeometry {
        MapGeometry(bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)), projection: .top, mode: .surface, plane: 0)
    }

    private func emptyTile(unknown: Bool) -> MapOverviewColumn {
        let column = ChunkColumn(address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [unknown ? .omitted : .air], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
        var colors: [BlockState: UInt32] = [:]
        return MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
    }

    func testCachedSurfaceKeepsUnknownPixelsUncoveredOnFirstAndRepeatedBuilds() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        for z in 0..<16 { for x in 0..<16 { indices[x + z * 16] = 1 } }
        indices[1 + 16 + 8 * 256] = 2
        let column = ChunkColumn(address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, stone, .omitted], indices: indices)], sourceBytes: 0, fingerprint: 0)
        var colors: [BlockState: UInt32] = [:]
        let tile = MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
        let cache = MapHistoryCache(), tiles = MapTileCache()
        for _ in 0..<2 {
            let frame = try cache.build([MapSurfaceSnapshot(tile: tile, revision: 1)], geometry: geometry,
                materials: materials, tiles: tiles, check: {})
            XCTAssertEqual(frame.known?[17], 0)
            XCTAssertNil(frame.exactPosition(x: 1.5 / 16, z: 1.5 / 16))
            XCTAssertEqual(Array(frame.pixels[68..<72]), [0, 0, 0, 0])
            XCTAssertEqual(frame.exactPosition(x: 2.5 / 16, z: 1.5 / 16), .init(x: 2, y: 0, z: 1))
            let textures = try XCTUnwrap(frame.textures)
            XCTAssertEqual(textures.indices[17], 0)
            XCTAssertGreaterThan(textures.indices[18], 0)
        }
        XCTAssertEqual(cache.statistics.builds, 1)
        XCTAssertEqual(cache.statistics.hits, 1)
    }

    func testKnowledgeAloneInvalidatesRetainedSurfaceAndItsRaster() throws {
        var retained = MapSurfaceRetention()
        let cache = MapHistoryCache(), tiles = MapTileCache()
        XCTAssertTrue(retained.record(emptyTile(unknown: false), revision: 1, signature: nil, entities: []))
        let first = try cache.build(Array(retained.snapshots.values), geometry: geometry, materials: materials, tiles: tiles, check: {})
        XCTAssertTrue(try XCTUnwrap(first.known).allSatisfy { $0 == 255 })
        XCTAssertTrue(retained.record(emptyTile(unknown: true), revision: 2, signature: nil, entities: []))
        let unknown = try cache.build(Array(retained.snapshots.values), geometry: geometry, materials: materials, tiles: tiles, check: {})
        XCTAssertTrue(try XCTUnwrap(unknown.known).allSatisfy { $0 == 0 })
        XCTAssertEqual(retained.snapshots[address]?.revision, 2)
        XCTAssertFalse(retained.record(emptyTile(unknown: true), revision: 3, signature: nil, entities: []))
        XCTAssertEqual(retained.snapshots[address]?.revision, 2)
        XCTAssertEqual(cache.statistics.builds, 2)
        XCTAssertTrue(retained.record(emptyTile(unknown: false), revision: 4, signature: nil, entities: []))
        let restored = try cache.build(Array(retained.snapshots.values), geometry: geometry, materials: materials, tiles: tiles, check: {})
        XCTAssertTrue(try XCTUnwrap(restored.known).allSatisfy { $0 == 255 })
    }
}
