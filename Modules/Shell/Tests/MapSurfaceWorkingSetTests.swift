import Assets
import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapSurfaceWorkingSetTests: XCTestCase {
    private func materials() -> MaterialLibrary {
        let rgba: [UInt8] = Array(repeating: [90, 120, 150, 255], count: 256).flatMap { $0 }
        return MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: rgba)], layers: ["stone": 0])
    }

    private func tile(at address: ColumnAddress) -> MapOverviewColumn {
        let samples = (0..<256).map { index in
            MapSurfaceSample(states: [BlockState(name: "minecraft:stone", properties: ["sample": "\(index%32)"])], biome: "minecraft:plains")
        }
        return MapOverviewColumn(
            address: address, sections: [:], surface: [UInt32](repeating: 0xff96_785a, count: 256),
            heights: [Int32](repeating: 70, count: 256), samples: samples)
    }

    func testFullRadiusRetainsSurfaceProductsAndOnlyRebuildsChangedColumn() throws {
        let materials = materials()
        let cache = MapHistoryCache()
        let tiles = MapTileCache()
        let geometry = LocalMapGeometry.surface(at: SIMD3(8, 128, 8), height: .overworld)
        var snapshots = geometry.columns.filter { $0.x * $0.x + $0.z * $0.z <= 32 * 32 }.map {
            MapSurfaceSnapshot(tile: tile(at: $0), revision: 1)
        }
        let first = try cache.build(snapshots, geometry: geometry, materials: materials, tiles: tiles, check: {})
        XCTAssertEqual(snapshots.count, 3209)
        XCTAssertEqual(cache.statistics.entries, 3209)
        XCTAssertEqual(cache.statistics.evictions, 0)
        XCTAssertLessThanOrEqual(cache.statistics.bytes, 16 << 20)
        let before = cache.statistics
        let warm = try cache.build(snapshots, geometry: geometry, materials: materials, tiles: tiles, check: {})
        XCTAssertEqual(cache.statistics.builds, before.builds)
        XCTAssertEqual(cache.statistics.hits - before.hits, 3209)
        XCTAssertEqual(first.pixels, warm.pixels)
        XCTAssertEqual(first.depths, warm.depths)
        XCTAssertEqual(first.known, warm.known)
        var changed = snapshots[0].tile
        changed.surface?[0] = 0xff11_2233
        changed.heights?[0] = 72
        snapshots[0] = MapSurfaceSnapshot(tile: changed, revision: 2)
        let result = try cache.build(snapshots, geometry: geometry, materials: materials, tiles: tiles, check: {})
        XCTAssertEqual(cache.statistics.builds - before.builds, 1)
        let fresh = try MapHistoryRaster.build(snapshots.map(\.tile), geometry: geometry, materials: materials, check: {}, nativeTextures: true)
        XCTAssertEqual(result.pixels, fresh.pixels)
        XCTAssertEqual(result.depths, fresh.depths)
        XCTAssertEqual(result.known, fresh.known)
        XCTAssertEqual(result.textures?.indices, fresh.textures?.indices)
        XCTAssertEqual(result.textures?.tiles.map(\.pixels), fresh.textures?.tiles.map(\.pixels))
    }

    func testEvictionReleasesSharedImagesAndCancellationKeepsCacheEmpty() throws {
        let materials = materials()
        let cache = MapHistoryCache(byteLimit: 0)
        let tiles = MapTileCache()
        let geometry = MapGeometry(bounds: .init(.init(x: 0, y: -64, z: 0), .init(x: 15, y: 319, z: 15)), projection: .top, mode: .surface, plane: 0)
        let snapshots = [MapSurfaceSnapshot(tile: tile(at: .init(x: 0, z: 0)), revision: 1)]
        for _ in 0..<3 {
            _ = try cache.build(snapshots, geometry: geometry, materials: materials, tiles: tiles, check: {})
            XCTAssertEqual(cache.statistics.entries, 0)
            XCTAssertEqual(cache.statistics.bytes, 0)
        }
        XCTAssertEqual(cache.statistics.evictions, 3)
        let fresh = MapHistoryCache()
        XCTAssertThrowsError(try fresh.build(snapshots, geometry: geometry, materials: materials, tiles: tiles, check: { throw CancellationError() }))
        XCTAssertEqual(fresh.statistics.bytes, 0)
        XCTAssertEqual(fresh.statistics.entries, 0)
    }

    func testSurfaceOwnerVersionsOnlyChangedTileAndPublishesCacheMetrics() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let overview = MapOverview(store: WorldStore(world: world), materials: materials())
        let geometry = MapGeometry(bounds: .init(.init(x: 0, y: -64, z: 0), .init(x: 31, y: 319, z: 15)), projection: .top, mode: .surface, plane: 0)
        let a = tile(at: .init(x: 0, z: 0))
        let b = tile(at: .init(x: 1, z: 0))
        await overview.record(a)
        await overview.record(b)
        _ = await overview.project(geometry, view: DocumentView(), revision: 1)
        let before = await overview.statistics()
        await overview.record(a)
        let unchanged = await overview.statistics()
        XCTAssertEqual(unchanged.revision, before.revision)
        var changed = a
        changed.heights?[0] = 72
        await overview.record(changed)
        let prepared = await overview.project(geometry, view: DocumentView(), revision: 2)
        let frame = try XCTUnwrap(prepared)
        let after = await overview.statistics()
        XCTAssertEqual(after.revision, before.revision + 1)
        XCTAssertEqual(after.raster?.builds, (before.raster?.builds ?? 0) + 1)
        XCTAssertEqual(after.raster?.hits, 1)
        XCTAssertEqual(frame.depths?[0], 319 - 72)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(after)) as? [String: Any])
        let raster = try XCTUnwrap(report["raster"] as? [String: Any])
        XCTAssertEqual(raster["builds"] as? Int, 3)
        await overview.stop()
    }
}
