import Assets
import Diagnostics
import Document
import Maps
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapWorkingSetMeasurementsTests: XCTestCase {
    func testReadOnlyFullRadiusContinuousDepthFlight() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_WORKING_SET_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_MAP_WORKING_SET_WORLD to run this optional fixture scenario")
        }
        let fixture = try FullRadiusFlightFixture(path: path)
        defer { fixture.remove() }
        try await fixture.measure()
    }

    func testReadOnlyFullRadiusSurfaceWorkingSet() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_WORKING_SET_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_MAP_WORKING_SET_WORLD to run this optional fixture scenario")
        }
        let materials = try TestResources.materials()
        let store = WorldStore(world: URL(fileURLWithPath: path))
        let overview = MapOverview(store: store, materials: materials)
        let position = SIMD3<Double>(-944.6, 156.5, 444.9)
        let center = ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
        await store.setCartographyCenter(center)
        await overview.setLocalCenter(center)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        let started = ProcessInfo.processInfo.systemUptime
        var generated = 0
        for z in -32...32 {
            for x in -32...32 where x * x + z * z <= 32 * 32 {
                do { if try await store.read(center.offset(x, z)) != nil { generated += 1 } } catch WorldError.notGenerated {}
            }
        }
        await overview.waitUntilIdle()
        let readMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let reads = await store.statistics()
        let decodes = await store.cartographyStatistics().decodes
        let cache = await overview.rasterCache
        var samples: [[String: Any]] = []
        for offset in [0, 0, 16, 0, 512, 0] {
            let geometry = LocalMapGeometry.surface(at: position + SIMD3(Double(offset), 0, 0), height: .overworld)
            let before = cache.statistics
            let start = ProcessInfo.processInfo.systemUptime
            let prepared = await overview.project(geometry, view: DocumentView(), revision: 1)
            let frame = try XCTUnwrap(prepared)
            let after = cache.statistics
            let history = await overview.statistics()
            samples.append([
                "offset_blocks": offset, "milliseconds": (ProcessInfo.processInfo.systemUptime - start) * 1000,
                "builds": after.builds - before.builds, "hits": after.hits - before.hits, "cache_bytes": after.bytes,
                "cache_entries": after.entries, "evictions": after.evictions - before.evictions,
                "known_pixels": frame.known?.filter { $0 == 255 }.count ?? 0, "missing_known_columns": history.missingKnownColumns,
                "process_memory": ProcessMemory.read()?.fields ?? [:],
            ])
            XCTAssertEqual(history.missingKnownColumns, 0)
        }
        let finalReads = await store.statistics()
        let finalDecodes = await store.cartographyStatistics().decodes
        XCTAssertEqual(finalReads.reads, reads.reads)
        XCTAssertEqual(finalDecodes, decodes)
        let volumes = await store.cartographyVolumeStatistics()
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let report: [String: Any] = [
            "scope":
                "Full read-only R32 circle; repeated Surface, chunk shift, return and 512-block request shift; CPU publication, no GPU present or OS cache reset",
            "generated_columns": generated, "visited_reads_and_surface_ms": readMS, "configuration": configuration,
            "volume_entries": volumes.entries, "volume_bytes": volumes.bytes, "samples": samples,
        ]
        let label = ProcessInfo.processInfo.environment["STRUCTURA_MAP_WORKING_SET_LABEL"] ?? "current"
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: "/tmp/structura-map-working-set-\(label)-\(configuration).json"))
        await overview.stop()
    }
}

@MainActor private final class FullRadiusFlightFixture {
    let store: WorldStore
    let document: WorldDocument
    let maps = MapSession()
    let materials: MaterialLibrary
    let draft = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let position = SIMD3<Double>(-944.6, 156.5, 444.9)

    init(path: String) throws {
        let world = URL(fileURLWithPath: path)
        let store = WorldStore(world: world)
        self.store = store
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        materials = try TestResources.materials()
    }

    func measure() async throws {
        await maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        maps.update(position: position, sideVisible: false)
        await maps.waitUntilIdle()
        let center = ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
        let started = ProcessInfo.processInfo.systemUptime
        var generated = 0
        for z in -32...32 {
            for x in -32...32 where x * x + z * z <= 32 * 32 {
                do { if try await store.read(center.offset(x, z)) != nil { generated += 1 } } catch WorldError.notGenerated {}
            }
        }
        await maps.waitUntilIdle()
        let sourceMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
        XCTAssertGreaterThan(generated, 0)
        let before = await store.statistics()
        let decodes = await store.cartographyStatistics().decodes
        let coldStarted = ProcessInfo.processInfo.systemUptime
        maps.update(position: position, sideVisible: true)
        await maps.waitUntilIdle()
        let coldMS = (ProcessInfo.processInfo.systemUptime - coldStarted) * 1000
        let cold = try JSONSerialization.jsonObject(with: await maps.diagnostics())
        let movingStarted = ProcessInfo.processInfo.systemUptime
        var rendered: [UUID?] = [nil, nil]
        var publications: [[String: Any]] = []
        var ticks = 0
        while ProcessInfo.processInfo.systemUptime - movingStarted < 10 {
            let elapsed = ProcessInfo.processInfo.systemUptime - movingStarted
            maps.update(position: position + SIMD3(elapsed * 8, 0, elapsed * 8), sideVisible: true)
            for (index, plane) in maps.crossSections.enumerated() {
                guard let frame = plane.frame, frame.renderID != rendered[index] else { continue }
                rendered[index] = frame.renderID
                publications.append([
                    "elapsed_ms": elapsed * 1000, "projection": plane.projection.rawValue,
                    "plane": frame.geometry?.plane ?? 0, "known_pixels": frame.known?.filter { $0 == 255 }.count ?? 0,
                ])
            }
            ticks += 1
            try await Task.sleep(for: .milliseconds(16))
        }
        await maps.waitUntilIdle()
        let moving = try JSONSerialization.jsonObject(with: await maps.diagnostics())
        var transitions: [[String: Any]] = []
        for offset in [0, 512, 0] {
            let start = ProcessInfo.processInfo.systemUptime
            maps.update(position: position + SIMD3(Double(offset), 0, Double(offset)), sideVisible: true)
            await maps.waitUntilIdle()
            let diagnostics = try JSONSerialization.jsonObject(with: await maps.diagnostics())
            transitions.append([
                "offset_blocks": offset, "milliseconds": (ProcessInfo.processInfo.systemUptime - start) * 1000,
                "maps": diagnostics, "process_memory": ProcessMemory.read()?.fields ?? [:],
            ])
        }
        let after = await store.statistics()
        let finalDecodes = await store.cartographyStatistics().decodes
        XCTAssertEqual(after.reads, before.reads)
        XCTAssertEqual(finalDecodes, decodes)
        XCTAssertGreaterThan(publications.filter { $0["projection"] as? String == "North" }.count, 1)
        XCTAssertGreaterThan(publications.filter { $0["projection"] as? String == "East" }.count, 1)
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let report: [String: Any] = [
            "scope":
                "Full visited R32 circle; 10 seconds of 8 blocks/s diagonal depth motion with 16 ms input ticks; return, diagonal 512-block teleport and return. CPU frames sampled after publication; no GPU present or new world reads",
            "configuration": configuration, "generated_columns": generated, "source_ms": sourceMS, "cold_cpu_ms": coldMS,
            "cold": cold, "moving": moving, "ticks": ticks, "publications": publications, "transitions": transitions,
            "new_reads": after.reads - before.reads, "new_anvil_decodes": finalDecodes - decodes,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: "/tmp/structura-map-full-flight-\(configuration).json"))
        await maps.retire().value
    }

    func remove() { try? FileManager.default.removeItem(at: draft) }
}
