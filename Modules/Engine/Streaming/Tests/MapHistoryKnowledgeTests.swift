import Assets
import Document
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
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

    func testGroundEditsUnderDeepPartialModelsRefreshRetainedPixelsThroughUndoAndRedo() throws {
        let materials = try TestResources.java1211Materials()
        let grass = try BlockCatalog.resolve("grass_block"), stone = try BlockCatalog.resolve("stone")
        let fence = try BlockCatalog.resolve("acacia_fence"), origin = BlockPosition(x: -1, y: -17, z: -1)
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 18, 1), palette: [grass, fence],
            indices: [0] + Array(repeating: 1, count: 17), objects: [])
        let source = try XCTUnwrap(ClipboardColumns.build(value, at: origin).values.first)
        let edit = RegionEdit(selection: BlockSelection(origin, origin), state: stone)
        let prepared = try EditPreparation.column(source, view: DocumentView(), edits: [edit], placements: [[]])
        XCTAssertEqual(prepared.count, 1)
        let geometry = MapGeometry(bounds: value.selection(at: origin), projection: .top, mode: .surface, plane: 0)
        var view = DocumentView(), retained = MapSurfaceRetention(), colors: [BlockState: UInt32] = [:]
        let cache = MapHistoryCache(), tiles = MapTileCache()
        var previous: MapOverviewColumn?, images: [[UInt8]] = []
        for revision in 1...4 {
            if revision > 1 { try view.apply(prepared.pages, forward: revision != 3) }
            let ground = revision % 2 == 0 ? stone : grass
            let tile = MapOverviewColumn.build(view.column(source), materials: materials, colors: &colors, includeVolume: false)
            let sample = try XCTUnwrap(tile.samples?[255])
            XCTAssertEqual(sample.states, Array(repeating: fence, count: 17) + [ground])
            if let previous {
                XCTAssertEqual(tile.surface, previous.surface)
                XCTAssertEqual(tile.heights, previous.heights)
                XCTAssertNotEqual(tile.samples, previous.samples)
            }
            XCTAssertTrue(retained.record(tile, revision: UInt64(revision), signature: nil, entities: []))
            let expected = try tiles.tile(sample.states.map { MapTileKey(state: $0, biome: sample.biome) }, projection: .top, materials: materials)
            for _ in 0..<2 {
                let frame = try cache.build(Array(retained.snapshots.values), geometry: geometry, materials: materials, tiles: tiles, check: {})
                XCTAssertEqual(frame.exactPosition(x: 0.5, z: 0.5), .init(x: -1, y: 0, z: -1))
                let textures = try XCTUnwrap(frame.textures), id = try XCTUnwrap(textures.indices.first)
                let pixels = textures.tiles[Int(id) - 1].pixels
                XCTAssertEqual(pixels.count, expected.pixels.count)
                XCTAssertEqual(zip(pixels, expected.pixels).filter { $0 != $1 }.count, 0)
                if images.count < revision { images.append(pixels) }
            }
            previous = tile
        }
        XCTAssertNotEqual(images[0], images[1])
        XCTAssertEqual(images[0], images[2])
        XCTAssertEqual(images[1], images[3])
        XCTAssertEqual(cache.statistics.builds, 4)
        XCTAssertEqual(cache.statistics.hits, 4)
        XCTAssertEqual(source.sections[origin.section]?.state(15, origin.y & 15, 15), grass)
    }
}
