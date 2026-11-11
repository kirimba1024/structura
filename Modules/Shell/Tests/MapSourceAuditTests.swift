import Assets
import Concurrency
import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

final class MapSourceAuditTests: XCTestCase {
    func testMeasureInitialSideMapStages() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        try await initialSideMapStages(path: ProcessInfo.processInfo.environment["STRUCTURA_LOCAL_MAP_WORLD"])
    }

    func testInitialSideMapsRemainReadOnlyAndMatchUntiledProducts() async throws {
        try await initialSideMapStages(path: nil)
    }

    private func initialSideMapStages(path: String?) async throws {
        let world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        defer { if path == nil { try? FileManager.default.removeItem(at: world) } }
        let materials = try path == nil ? MaterialLibrary(textures: [], layers: [:]) : TestResources.materials()
        let position = path == nil ? SIMD3<Double>(8, 90, 8) : SIMD3<Double>(-944.6, 156.5, 444.9)
        let center = ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
        let store = WorldStore(world: world)
        let overview = MapOverview(store: store, materials: materials)
        await store.setCartographyCenter(center)
        await overview.setLocalCenter(center)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        let started = ProcessInfo.processInfo.systemUptime
        let radius = path == nil ? 0 : 32
        var generated = 0
        for z in -radius...radius {
            for x in -radius...radius where x * x + z * z <= radius * radius {
                do { if try await store.read(center.offset(x, z)) != nil { generated += 1 } } catch WorldError.notGenerated {}
            }
        }
        await overview.waitUntilIdle()
        XCTAssertGreaterThan(generated, 0)
        let readsMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let before = await store.statistics()
        let volumeBefore = await store.cartographyStatistics()
        var samples: [Data] = []
        let worker = WorkPool(name: "Initial map stages", count: 1)
        for direction in [OrthographicProjection.north, .east] {
            samples.append(try await initialProjection(direction, position: position, store: store, materials: materials, worker: worker))
        }
        let after = await store.statistics()
        let volumeAfter = await store.cartographyStatistics()
        XCTAssertEqual(before.reads, after.reads)
        XCTAssertEqual(volumeBefore.decodes, volumeAfter.decodes)
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let report: [String: Any] = [
            "scope": "Initial R32 side maps after sequential visited-source reads, fresh raster and texture caches; no GPU present or OS cache reset",
            "configuration": configuration, "world": path == nil ? "synthetic fixture" : "A (read-only)",
            "generated_columns": generated, "visited_reads_and_surface_ms": readsMS,
            "new_reads": after.reads - before.reads, "new_anvil_decodes": volumeAfter.decodes - volumeBefore.decodes,
            "samples": try samples.map { try JSONSerialization.jsonObject(with: $0) },
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: "/tmp/structura-initial-map-stages-\(configuration).json"))
        await overview.stop()
    }

    private func initialProjection(
        _ direction: OrthographicProjection, position: SIMD3<Double>, store: WorldStore, materials: MaterialLibrary, worker: WorkPool
    ) async throws -> Data {
        let geometry = LocalMapGeometry.plane(at: position, height: .overworld, projection: direction, projects: true)
        let start = ProcessInfo.processInfo.systemUptime
        let columns = try await store.cartographyColumns(geometry.columns)
        let restoreMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
        return try await worker.runCancellable { check in
            let start = ProcessInfo.processInfo.systemUptime
            let map = try MapProjectionRaster.build(geometry, columns: columns, materials: materials, check: check)
            let rasterMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let textureStart = ProcessInfo.processInfo.systemUptime
            let tiles = MapTileCache()
            let textures = try MapTextureGrid.build(map, geometry: geometry, columns: columns, materials: materials, cache: tiles, check: check)
            let textureMS = (ProcessInfo.processInfo.systemUptime - textureStart) * 1000
            let textureStats = tiles.statistics
            let tiledStart = ProcessInfo.processInfo.systemUptime
            let tiled = try MapRasterCache().build(geometry, columns: columns, view: DocumentView(), materials: materials, tiles: MapTileCache(), check: check)
            guard tiled.raster.pixels == map.pixels, tiled.raster.depths == map.depths, tiled.raster.known == map.known else {
                throw WorldError.invalid("Tiled preparation differs from the full map")
            }
            return try JSONSerialization.data(
                withJSONObject: [
                    "projection": direction.rawValue, "columns": columns.count,
                    "restore_ms": restoreMS, "raster_ms": rasterMS, "texture_ms": textureMS,
                    "tiled_raster_and_textures_ms": (ProcessInfo.processInfo.systemUptime - tiledStart) * 1000,
                    "texture_tiles": textures?.tiles.count ?? 0, "texture_block_builds": textureStats.blocks,
                    "texture_composite_builds": textureStats.composites, "texture_cache_hits": textureStats.hits,
                    "texture_cache_bytes": textureStats.bytes,
                ], options: [.sortedKeys])
        }
    }

    func testMeasureSourceDecodeAndSurfaceSeparately() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_STAGE_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_MAP_STAGE_WORLD to run this optional fixture scenario")
        }
        let reader = AnvilReader(world: URL(fileURLWithPath: path))
        let materials = try TestResources.materials()
        let result = try await WorkPool(name: "Map stage measurement", count: 1).run {
            var samples: [[String: Any]] = []
            var ungenerated = 0
            let center = ColumnAddress(x: 52, z: 42)
            for z in -8...8 {
                for x in -8...8 where x * x + z * z <= 64 {
                    let address = center.offset(x, z)
                    let started = ProcessInfo.processInfo.systemUptime
                    guard let source = try reader.source(address) else { continue }
                    let read = ProcessInfo.processInfo.systemUptime
                    let column: ChunkColumn
                    do { column = try AnvilReader.decode(source, address: address) } catch WorldError.notGenerated {
                        ungenerated += 1
                        continue
                    }
                    let decoded = ProcessInfo.processInfo.systemUptime
                    var colors: [BlockState: UInt32] = [:]
                    let tile = try MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
                    guard tile.surface?.count == 256, tile.heights?.count == 256 else {
                        throw WorldError.invalid("Surface preparation returned an incomplete column")
                    }
                    samples.append([
                        "read_ms": (read - started) * 1000, "decode_ms": (decoded - read) * 1000,
                        "surface_ms": (ProcessInfo.processInfo.systemUptime - decoded) * 1000, "source_bytes": source.payload.count,
                    ])
                }
            }
            return try JSONSerialization.data(
                withJSONObject: [
                    "scope":
                        "Sequential source read, decode and 16² Surface preparation; local R8 around 843/674; real client materials; no scene, GPU present or OS cache reset",
                    "configuration": "Release required for performance comparison", "samples": samples, "ungenerated": ungenerated,
                ], options: [.prettyPrinted, .sortedKeys])
        }
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: result) as? [String: Any])
        XCTAssertFalse((report["samples"] as? [[String: Any]] ?? []).isEmpty)
        try result.write(to: URL(fileURLWithPath: "/tmp/structura-map-stage-measurement.json"))
    }

    func testSourceErrorsRemainVisibleAndTerrainReadsDoNotRequireEntityFiles() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_AUDIT_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_MAP_AUDIT_WORLD to run this optional fixture scenario")
        }
        let store = WorldStore(world: URL(fileURLWithPath: path))
        let catalog = try await store.mapCatalog()
        var errors: [String: Int] = [:]
        var complete = 0
        var ungenerated = 0
        for address in catalog.keys.sorted().prefix(8192) {
            do { if try await store.readTerrain(address) != nil { complete += 1 } } catch WorldError.notGenerated { ungenerated += 1 } catch {
                errors[error.localizedDescription, default: 0] += 1
            }
        }
        print("MAP_SOURCE_AUDIT complete \(complete), ungenerated \(ungenerated), errors \(errors)")
        try JSONSerialization.data(withJSONObject: ["complete": complete, "ungenerated": ungenerated, "errors": errors], options: [.sortedKeys]).write(
            to: URL(fileURLWithPath: "/tmp/structura-map-source-audit.json"))
        XCTAssertTrue(errors.isEmpty)
    }
}
