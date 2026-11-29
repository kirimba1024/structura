import Concurrency
import Document
import Formats
import Foundation
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import Streaming
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class WorkVolumeMeasurementsTests: XCTestCase {
    func testOneCellUploadsOnlyItsTerrainDependenciesAtThreeHeights() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        var rows: [[String: Any]] = []
        for height in [1, 16, 64] {
            rows.append(try await editOneCell(sections: height, device: device))
        }
        try write("terrain-work", ["cases": rows])
    }

    private func editOneCell(sections: Int, device: any MTLDevice) async throws -> [String: Any] {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let points = (-1...2).flatMap { z in (-1...2).map { ColumnAddress(x: $0, z: z) } }
        try Self.populate(world, addresses: points, sections: sections)
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let materials = ScenarioFixture.materials
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .normal)
        let destination = WorkVolumeTerrainDestination(renderer)
        let (updates, publication) = AsyncStream<StreamingStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let coordinator = TerrainCoordinator(world: world, materials: materials, renderer: destination, radius: 64, store: store) { publication.yield($0) }
        let result: [String: Any]
        do {
            await coordinator.update(position: SIMD3(8, 8, 8))
            let before = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
            XCTAssertEqual(before.loaded, points.count)
            let cell = BlockPosition(x: 8, y: 8, z: 8)
            let stable = ColumnAddress(x: 2, z: 0)
            let unaffected = await destination.installedRevision(stable)
            XCTAssertEqual(unaffected, 0)
            let change = try await document.fill(BlockSelection(cell, cell), with: .air, id: UUID())
            await coordinator.invalidate(change)
            let after = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
            let delivered = await destination.receipts(at: change.revision)
            let reads = after.products.sourceReads - before.products.sourceReads
            let decodes = after.products.decodes - before.products.decodes
            let built = after.products.meshBuilds - before.products.meshBuilds
            let evaluated = after.products.meshSections - before.products.meshSections
            XCTAssertEqual(change.changedBlocks, 1)
            XCTAssertEqual(change.affected, Set([cell.column] + cell.column.neighbors))
            XCTAssertEqual(Set(delivered.columns), change.affected)
            XCTAssertEqual(delivered.columns.count, 9)
            XCTAssertEqual(built, 9)
            XCTAssertEqual(evaluated, 9 * sections)
            XCTAssertEqual(reads, 0)
            XCTAssertEqual(decodes, 0)
            XCTAssertEqual(after.loaded, before.loaded)
            XCTAssertTrue(after.errors.isEmpty)
            let stableRevision = await destination.installedRevision(stable)
            XCTAssertEqual(stableRevision, unaffected)
            let edited = try await document.column(cell.column)
            XCTAssertEqual(edited?.sections[cell.section]?.state(8, 8, 8), .air)
            let data = await renderer.report()
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(report["pending_replacements"] as? Int, 0)
            XCTAssertEqual(report["resident_columns"] as? Int, points.count)
            XCTAssertEqual(report["document_revision"] as? UInt64, change.revision)
            result = [
                "sections_per_column": sections, "loaded_columns": after.loaded, "changed_cells": change.changedBlocks,
                "reads": reads, "decodes": decodes, "meshed_columns": built, "evaluated_sections": evaluated,
                "accepted_packets": delivered.columns.count, "accepted_packet_bytes": delivered.bytes,
                "unaffected_column_revision": try XCTUnwrap(stableRevision),
            ]
        } catch {
            publication.finish()
            await coordinator.finish()
            await renderer.finish()
            throw error
        }
        publication.finish()
        await coordinator.finish()
        await renderer.finish()
        return result
    }

    func testCancellingOneHundredMapTargetsReleasesWorkAndReusesTheFreshFrame() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        var published: [MapFrame] = []
        let map = WorldMap(store: store, materials: ScenarioFixture.materials) { published.append($0) }
        let scheduler = WorkScheduler.shared
        let originalMode = scheduler.report().mode
        let pool = await map.compute
        let initial = scheduler.report().categories.first { $0.name == "Map preparation" }
        let started = Mutex(0)
        let firstRunning = expectation(description: "The first map request holds the worker")
        let lastRunning = expectation(description: "The last map request holds the worker")
        let releaseFirst = DispatchSemaphore(value: 0)
        let releaseLast = DispatchSemaphore(value: 0)
        scheduler.configure(.profile) { category, execute in
            if category == "Map preparation" {
                let order = started.withLock { count in
                    count += 1
                    return count
                }
                switch order {
                case 1:
                    firstRunning.fulfill()
                    _ = releaseFirst.wait(timeout: .now() + .seconds(5))
                case 2:
                    lastRunning.fulfill()
                    _ = releaseLast.wait(timeout: .now() + .seconds(5))
                default:
                    break
                }
            }
            return execute()
        }
        defer {
            releaseFirst.signal()
            releaseLast.signal()
            scheduler.configure(originalMode)
        }
        let bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        func geometry(_ plane: Int) -> MapGeometry { MapGeometry(bounds: bounds, projection: .top, mode: .slice, plane: plane) }
        let view = DocumentView()
        await map.update(geometry: geometry(0), view: view, revision: 1, includeMarkers: false)
        await fulfillment(of: [firstRunning], timeout: 3)
        await map.update(geometry: geometry(1), view: view, revision: 2, includeMarkers: false)
        try await waitUntil { pool.outstanding == 2 }
        for index in 3...100 {
            await map.update(geometry: geometry((index - 1) % 16), view: view, revision: UInt64(index), includeMarkers: false)
        }
        try await waitUntil { pool.outstanding == 2 }
        releaseFirst.signal()
        await fulfillment(of: [lastRunning], timeout: 3)
        XCTAssertEqual(pool.outstanding, 1)
        let cancelledAt = ProcessInfo.processInfo.systemUptime
        await map.stop()
        releaseLast.signal()
        try await waitUntil {
            let activity = await map.statistics()
            return pool.outstanding == 0 && activity.active == 0
        }
        let releaseMilliseconds = (ProcessInfo.processInfo.systemUptime - cancelledAt) * 1000
        let cancelled = await map.statistics()
        let work = try XCTUnwrap(scheduler.report().categories.first { $0.name == "Map preparation" })
        let waitingCancellations = work.cancelledWhileWaiting - (initial?.cancelledWhileWaiting ?? 0)
        let releasedWorkers = work.cancellationRelease.count - (initial?.cancellationRelease.count ?? 0)
        let cancelledWorkers = work.cancellationRequests - (initial?.cancellationRequests ?? 0)
        XCTAssertLessThanOrEqual(releaseMilliseconds, 250)
        XCTAssertGreaterThan(waitingCancellations, 0)
        XCTAssertEqual(cancelledWorkers, 2)
        XCTAssertEqual(releasedWorkers, cancelledWorkers)
        XCTAssertEqual(cancelled.published, 0)
        XCTAssertEqual(cancelled.discarded, cancelled.requests)
        XCTAssertTrue(published.isEmpty)

        let latest = geometry(13)
        await map.update(geometry: latest, view: view, revision: 102, includeMarkers: false)
        await map.waitUntilIdle()
        let first = try XCTUnwrap(published.last)
        XCTAssertEqual(first.revision, 102)
        XCTAssertEqual(first.geometry, latest)
        XCTAssertTrue(first.isComplete)
        XCTAssertEqual(first.exactPosition(x: 0.5, z: 0.5)?.y, 13)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        let pixels = try renderer.snapshot(frame: first, region: first.region, width: 64, height: 64).pixels
        let base = await map.statistics()
        let storeBefore = await store.statistics()
        let uploads = renderer.uploads
        let uploadedBytes = renderer.uploadedBytes
        let allocations = renderer.textureAllocations
        for revision in UInt64(103)...114 {
            await map.update(geometry: latest, view: view, revision: revision, includeMarkers: false)
            await map.waitUntilIdle()
            let frame = try XCTUnwrap(published.last)
            XCTAssertEqual(frame.revision, revision)
            XCTAssertEqual(frame.depths, first.depths)
            XCTAssertEqual(frame.known, first.known)
            XCTAssertEqual(frame.exactPosition(x: 0.5, z: 0.5), first.exactPosition(x: 0.5, z: 0.5))
            XCTAssertEqual(try renderer.snapshot(frame: frame, region: frame.region, width: 64, height: 64).pixels, pixels)
        }
        let final = await map.statistics()
        let storeAfter = await store.statistics()
        await map.finish()
        XCTAssertGreaterThan(uploads, 0)
        XCTAssertGreaterThan(uploadedBytes, 0)
        XCTAssertEqual(renderer.uploads, uploads)
        XCTAssertEqual(renderer.uploadedBytes, uploadedBytes)
        XCTAssertEqual(renderer.textureAllocations, allocations)
        XCTAssertEqual(storeAfter.reads, storeBefore.reads)
        XCTAssertEqual(storeAfter.decodes, storeBefore.decodes)
        XCTAssertEqual(final.rasterCache?.builds, base.rasterCache?.builds)
        XCTAssertEqual(final.published - base.published, 12)
        XCTAssertEqual(final.discarded, cancelled.discarded)
        try write(
            "map-work",
            [
                "targets": 100, "started_map_requests": cancelled.requests, "discarded_map_requests": cancelled.discarded,
                "replaced_before_start": 100 - cancelled.requests, "old_publications": cancelled.published,
                "cancelled_while_waiting": waitingCancellations, "running_cancellation_requests": cancelledWorkers,
                "workers_released_after_cancel": releasedWorkers,
                "cancel_to_idle_ms": releaseMilliseconds, "cancel_budget_ms": 250, "fresh_revision": first.revision,
                "fresh_exact_plane": try XCTUnwrap(first.exactPosition(x: 0.5, z: 0.5)?.y), "ready_repeats": final.published - base.published,
                "ready_reads": storeAfter.reads - storeBefore.reads, "ready_decodes": storeAfter.decodes - storeBefore.decodes,
                "ready_raster_builds": (final.rasterCache?.builds ?? 0) - (base.rasterCache?.builds ?? 0),
                "ready_uploads": renderer.uploads - uploads, "ready_uploaded_bytes": renderer.uploadedBytes - uploadedBytes,
                "ready_texture_allocations": renderer.textureAllocations - allocations, "initial_upload_bytes": uploadedBytes,
            ])
    }

    func testOneChunkSavePublishesOneRegionAndKeepsDistantDecodedData() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let untouched = ColumnAddress(x: 40, z: 0)
        try Self.populate(world, addresses: [untouched], sections: 1)
        let disk = AnvilReader(world: world)
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let distant = world.appendingPathComponent("region/r.1.0.mca")
        let beforeBytes = try Data(contentsOf: region)
        let distantBytes = try Data(contentsOf: distant)
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world, persistence: DocumentPersistence.world(world), sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        let point = BlockPosition(x: 8, y: 8, z: 8)
        _ = try await store.read(point.column)
        let cached = try await store.read(untouched)
        let block = BlockState(name: "minecraft:glass", properties: [:])
        let edit = try await document.fill(BlockSelection(point, point), with: block, id: UUID())
        XCTAssertEqual(edit.changedBlocks, 1)
        let before = await store.statistics()
        _ = try await document.save()
        let after = await store.statistics()
        let files = await document.presentation().savedFiles
        XCTAssertEqual(files.map { $0.file.resolvingSymlinksInPath() }, [region.resolvingSymlinksInPath()])
        XCTAssertEqual(files.map(\.removed), [false])
        let regions = try disk.regionFiles()
        let changedRegion = try XCTUnwrap(regions.first { $0.file.lastPathComponent == region.lastPathComponent })
        let storedColumns = try changedRegion.columns()
        XCTAssertEqual(storedColumns, [point.column])
        XCTAssertEqual(regions.count, 2)
        let finalBytes = try Data(contentsOf: region)
        XCTAssertNotEqual(finalBytes, beforeBytes)
        XCTAssertEqual(try Data(contentsOf: distant), distantBytes)
        XCTAssertEqual(try disk.read(point.column)?.sections[0]?.state(8, 8, 8), block)
        XCTAssertEqual(try disk.read(untouched), cached)
        let ready = try await store.read(untouched)
        let final = await store.statistics()
        XCTAssertEqual(ready, cached)
        XCTAssertEqual(final.reads, after.reads)
        XCTAssertEqual(final.decodes, after.decodes)
        let dirty = await document.status().isDirty
        XCTAssertFalse(dirty)
        try write(
            "save-work",
            [
                "changed_cells": edit.changedBlocks, "native_saved_columns": storedColumns.count, "published_region_files": files.count,
                "published_region_bytes": finalBytes.count, "region": region.lastPathComponent, "save_source_reads": after.reads - before.reads,
                "save_decodes": after.decodes - before.decodes, "distant_reads": final.reads - after.reads, "distant_decodes": final.decodes - after.decodes,
            ])
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !(await condition()) {
            guard ContinuousClock.now < deadline else { throw WorldError.invalid("Map worker state did not arrive") }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    private static func populate(_ world: URL, addresses: [ColumnAddress], sections: Int) throws {
        let blocks = NBT.compound(["palette": .list(type: 10, [BlockState(name: "minecraft:stone", properties: [:]).nbt])])
        let biomes = try AnvilWriter.defaultBiomes("minecraft:overworld")
        let pages: [NBT] = (0..<sections).map { y in .compound(["Y": .byte(Int8(y)), "block_states": blocks, "biomes": biomes]) }
        let values = try addresses.map { address in
            let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
            var root = try SaveWorldFixture.fields(AnvilWriter.emptyRoot(column, dimension: "minecraft:overworld", height: .overworld))
            root["sections"] = .list(type: 10, pages)
            return (address, try NBTWriter.encode(.compound(root)))
        }
        try AnvilWriter.write(Dictionary(uniqueKeysWithValues: values), to: world.appendingPathComponent("region"))
    }

    private func write(_ name: String, _ fields: [String: Any]) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] else { return }
        let output = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let report = fields.merging(["process_id": ProcessInfo.processInfo.processIdentifier]) { current, _ in current }
        try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]).write(to: output.appendingPathComponent(name + ".json"), options: .atomic)
    }
}

private actor WorkVolumeTerrainDestination: TerrainDestination {
    struct Receipt: Sendable {
        var columns: [ColumnAddress] = []
        var bytes = 0
    }

    private let renderer: MetalRenderer
    private var accepted: [UInt64: Receipt] = [:]
    private var revisions: [ColumnAddress: UInt64] = [:]

    init(_ renderer: MetalRenderer) { self.renderer = renderer }

    func install(_ packets: [TerrainPacket], removing: Set<ColumnAddress>, documentRevision: UInt64) async throws -> UInt64? {
        let installed = try await renderer.install(packets, removing: removing, documentRevision: documentRevision)
        if installed != nil {
            for packet in packets {
                accepted[documentRevision, default: Receipt()].columns.append(packet.address)
                accepted[documentRevision, default: Receipt()].bytes += packet.byteCount
                revisions[packet.address] = documentRevision
            }
            for address in removing { revisions.removeValue(forKey: address) }
        }
        return installed
    }

    func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) async -> Set<ColumnAddress> { await renderer.retain(addresses, revision: revision) }

    func invalidate(_ addresses: Set<ColumnAddress>, documentRevision: UInt64) async {
        await renderer.invalidate(addresses, documentRevision: documentRevision)
    }

    func receipts(at revision: UInt64) -> Receipt { accepted[revision] ?? Receipt() }
    func installedRevision(_ address: ColumnAddress) -> UInt64? { revisions[address] }
}
