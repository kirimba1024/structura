import Assets
import Document
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapRasterCacheTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let gold = BlockState(name: "minecraft:gold_block", properties: [:])

    private func columns() -> [ColumnAddress: ChunkColumn] {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in -1...2 {
            for x in -1...2 where !(x == 1 && z == -1) {
                let address = ColumnAddress(x: x, z: z)
                var indices = [UInt16](repeating: 0, count: 4096)
                for y in 0..<10 { for z in 0..<16 { for x in 0..<16 { indices[x + z * 16 + y * 256] = (x + z) % 7 == 0 ? 2 : 1 } } }
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955,
                    sections: [0: SectionPage(y: 0, palette: [BlockState.air, stone, gold], indices: indices)], sourceBytes: 0, fingerprint: 1)
            }
        }
        return columns
    }

    private func equivalent(_ product: MapRasterProduct, geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) throws {
        let expected = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        XCTAssertEqual(product.raster.pixels, expected.pixels)
        XCTAssertEqual(product.raster.depths, expected.depths)
        XCTAssertEqual(product.raster.terrainHeights, expected.terrainHeights)
        XCTAssertEqual(product.raster.known, expected.known)
        let textures = try MapTextureGrid.build(expected, geometry: geometry, columns: columns, materials: materials, cache: MapTileCache(), check: {})
        if let textures, let actual = product.textures {
            for i in textures.indices.indices {
                let wanted = textures.indices[i]
                let got = actual.indices[i]
                if wanted == 0 {
                    XCTAssertEqual(got, 0)
                } else {
                    XCTAssertGreaterThan(got, 0)
                    if got > 0 { XCTAssertEqual(actual.tiles[Int(got) - 1].pixels, textures.tiles[Int(wanted) - 1].pixels) }
                }
            }
        } else {
            XCTAssertEqual(textures == nil, product.textures == nil)
        }
    }

    func testChunkAndBandAssemblyMatchesFreshRastersWithClippedEdgesMissingColumnsAndReversedAxes() throws {
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(90), 120, 150, 255], count: 256).flatMap { $0 })], layers: ["stone": 0])
        let columns = columns()
        let cache = MapRasterCache()
        let tiles = MapTileCache()
        let bounds = BlockSelection(.init(x: -9, y: -4, z: -7), .init(x: 39, y: 19, z: 35))
        for projection in OrthographicProjection.allCases {
            for mode in [MapMode.projection, .slice] {
                let geometry = MapGeometry(bounds: bounds, projection: projection, mode: mode, plane: 3)
                let product = try cache.build(geometry, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
                try equivalent(product, geometry: geometry, columns: columns, materials: materials)
            }
        }
    }

    func testMovingSurfaceAndSideWindowReusesOverlappingTiles() throws {
        let materials = MaterialLibrary(textures: [], layers: [:])
        let columns = columns()
        let tiles = MapTileCache()
        for direction in [OrthographicProjection.top, .north, .west] {
            let cache = MapRasterCache()
            let first = MapGeometry(
                bounds: BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 31, y: 15, z: 31)), projection: direction, mode: .projection, plane: 0)
            _ = try cache.build(first, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
            var low = first.low
            var high = first.high
            low[direction.horizontalAxis] += 16
            high[direction.horizontalAxis] += 16
            let moved = MapGeometry(
                bounds: BlockSelection(.init(x: low.x, y: low.y, z: low.z), .init(x: high.x, y: high.y, z: high.z)), projection: direction, mode: .projection,
                plane: 0)
            let before = cache.statistics
            let product = try cache.build(moved, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
            let after = cache.statistics
            XCTAssertEqual(after.builds - before.builds, before.builds / 2)
            XCTAssertEqual(after.hits - before.hits, before.builds / 2)
            try equivalent(product, geometry: moved, columns: columns, materials: materials)
        }
    }

    func testOnlyChangedColumnOrAffectedSideBandIsRecomputedAndEntityOnlyRevisionReusesTerrain() throws {
        var columns = columns()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let tiles = MapTileCache()
        let bounds = BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 31, y: 15, z: 31))
        for direction in [OrthographicProjection.top, .north] {
            let geometry = MapGeometry(bounds: bounds, projection: direction, mode: .projection, plane: 0)
            let cache = MapRasterCache()
            _ = try cache.build(geometry, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
            let before = cache.statistics
            var view = DocumentView()
            view.entityDigests[.init(x: 0, z: 0)] = Data([1])
            _ = try cache.build(geometry, columns: columns, view: view, materials: materials, tiles: tiles, check: {})
            XCTAssertEqual(cache.statistics.builds, before.builds)
            view.pageDigests[.init(x: 0, z: 0)] = [0: Data([2])]
            let address = ColumnAddress(x: 0, z: 0)
            columns[address] = ChunkColumn(
                address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [gold], indices: [UInt16](repeating: 0, count: 4096))],
                sourceBytes: 0, fingerprint: 1)
            let product = try cache.build(geometry, columns: columns, view: view, materials: materials, tiles: tiles, check: {})
            XCTAssertEqual(cache.statistics.builds - before.builds, 1)
            try equivalent(product, geometry: geometry, columns: columns, materials: materials)
        }
    }

    func testHistoryReusesTilesAndKeepsExactHeightsWhenWindowMovesAndSourcesChange() throws {
        let materials = MaterialLibrary(textures: [], layers: [:])
        let tiles = MapTileCache()
        let cache = MapHistoryCache()
        var colors: [BlockState: UInt32] = [:]
        let sources = try columns().values.map { try MapOverviewColumn.build($0, materials: materials, colors: &colors, includeVolume: false) }
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: -8, y: -64, z: -8), .init(x: 39, y: 319, z: 39)), projection: .top, mode: .surface, plane: 0)
        let snapshots = sources.map { MapSurfaceSnapshot(tile: $0, revision: 1) }
        let first = try cache.build(snapshots, geometry: geometry, materials: materials, tiles: tiles, check: {})
        let fresh = try MapHistoryRaster.build(sources, geometry: geometry, materials: materials, check: {}, nativeTextures: true)
        XCTAssertEqual(first.pixels, fresh.pixels)
        XCTAssertEqual(first.depths, fresh.depths)
        XCTAssertEqual(first.known, fresh.known)
        let before = cache.statistics
        _ = try cache.build(snapshots, geometry: geometry, materials: materials, tiles: tiles, check: {})
        XCTAssertEqual(cache.statistics.builds, before.builds)
        XCTAssertEqual(cache.statistics.hits - before.hits, sources.count)
        var changed = sources
        changed[0].surface?[0] = 0xff11_2233
        let updated = changed.enumerated().map { MapSurfaceSnapshot(tile: $0.element, revision: $0.offset == 0 ? 2 : 1) }
        _ = try cache.build(updated, geometry: geometry, materials: materials, tiles: tiles, check: {})
        XCTAssertEqual(cache.statistics.builds - before.builds, 1)
    }

    func testCachesStayBoundedAndCancellationDoesNotAcceptUnfinishedProduct() throws {
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 31, y: 15, z: 31)), projection: .top, mode: .surface, plane: 0)
        let cache = MapRasterCache(byteLimit: 100, countLimit: 1)
        let materials = MaterialLibrary(textures: [], layers: [:])
        _ = try cache.build(geometry, columns: columns(), view: DocumentView(), materials: materials, tiles: MapTileCache(), check: {})
        XCTAssertLessThanOrEqual(cache.statistics.bytes, 100)
        XCTAssertLessThanOrEqual(cache.statistics.entries, 1)
        let fresh = MapRasterCache()
        XCTAssertThrowsError(
            try fresh.build(
                geometry, columns: columns(), view: DocumentView(), materials: materials, tiles: MapTileCache(), check: { throw CancellationError() }))
        XCTAssertEqual(fresh.statistics.entries, 0)
    }

    func testReservedRasterSurvivesEvictionWithoutUnpackingColumnsAgain() throws {
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 31, y: 15, z: 31)), projection: .top, mode: .surface, plane: 0)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let tiles = MapTileCache()
        let columns = columns()
        let cache = MapRasterCache(byteLimit: 24 << 10, countLimit: 4)
        _ = try cache.build(geometry, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
        let fingerprints = columns.mapValues(\.fingerprint)
        let plan = try cache.prepare(geometry, fingerprints: fingerprints, view: DocumentView(), materials: materials, check: {})
        XCTAssertTrue(plan.neededColumns.isEmpty)
        let moved = MapGeometry(bounds: BlockSelection(.init(x: -16, y: 0, z: -16), .init(x: -1, y: 15, z: -1)), projection: .top, mode: .surface, plane: 0)
        _ = try cache.build(moved, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
        let product = try cache.build(
            geometry, columns: [:], view: DocumentView(), materials: materials, fingerprints: fingerprints, plan: plan, tiles: tiles, check: {})
        try equivalent(product, geometry: geometry, columns: columns, materials: materials)
        XCTAssertThrowsError(
            try cache.build(geometry, columns: [:], view: DocumentView(), materials: materials, fingerprints: fingerprints, tiles: tiles, check: {}))
    }

    @MainActor func testFullRadiusPreparationReusesUnchangedBandsWithBoundedSources() throws {
        let geometry = LocalMapGeometry.plane(at: SIMD3(8, 128, 8), height: .overworld, projection: .north, projects: true)
        let page = SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in geometry.columns {
            columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page, 1: page, 2: page, 3: page], sourceBytes: 0, fingerprint: 1)
        }
        let cache = MapRasterCache()
        let tiles = MapTileCache()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let started = ProcessInfo.processInfo.systemUptime
        _ = try cache.build(geometry, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
        let cold = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let fingerprints = columns.mapValues(\.fingerprint)
        var view = DocumentView()
        view.pageDigests[.init(x: 0, z: 0)] = [0: Data([2])]
        let warmStarted = ProcessInfo.processInfo.systemUptime
        let plan = try cache.prepare(geometry, fingerprints: fingerprints, view: view, materials: materials, check: {})
        XCTAssertEqual(plan.neededColumns.count, 33)
        let needed = Set(plan.neededColumns)
        let before = cache.statistics.builds
        let product = try cache.build(
            geometry, columns: columns.filter { needed.contains($0.key) }, view: view, materials: materials, fingerprints: fingerprints, plan: plan,
            tiles: tiles, check: {})
        let warm = (ProcessInfo.processInfo.systemUptime - warmStarted) * 1000
        XCTAssertEqual(cache.statistics.builds - before, 1)
        XCTAssertEqual(product.raster.pixels.count, 1024 * 384 * 4)
        let baselineStarted = ProcessInfo.processInfo.systemUptime
        let baseline = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        let full = (ProcessInfo.processInfo.systemUptime - baselineStarted) * 1000
        XCTAssertEqual(product.raster.pixels, baseline.pixels)
        let report: [String: Any] = [
            "cold_cached_ms": cold, "changed_band_ms": warm, "full_raster_ms": full,
            "columns_in_scope": columns.count, "columns_needed_for_change": plan.neededColumns.count, "bands_rebuilt": 1, "cache_bytes": cache.statistics.bytes,
            "scope": "Synthetic R32 North, uniform four solid sections, no textures, CPU preparation only; no disk or GPU",
        ]
        #if DEBUG
            let suffix = "Debug"
        #else
            let suffix = "Release"
        #endif
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
            to: URL(fileURLWithPath: "/tmp/structura-map-raster-cache-\(suffix).json"))
    }
}
