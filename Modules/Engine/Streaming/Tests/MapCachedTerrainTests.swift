import Assets
import Document
import Formats
import Foundation
import MapsCore
import Meshing
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Streaming

final class MapCachedTerrainTests: XCTestCase {
    func testRepeatedTeleportRestoresExactSurfaceAndEntityMarkersWithoutPreparingOrReadingAgain() async throws {
        let fixture = try CachedTerrainMapFixture()
        defer { fixture.remove() }
        try await fixture.verifyTeleportReuse()
    }

    func testEditingOutsideTheLocalRadiusInvalidatesTheDormantSurface() async throws {
        let fixture = try CachedTerrainMapFixture()
        defer { fixture.remove() }
        try await fixture.verifyTeleportReuseAfterEdit()
    }

    func testSurfaceReusesItsFrameAcrossOutsideChangesAndRefreshesVisibleCoverage() async throws {
        let store = WorldStore(world: URL(fileURLWithPath: "/in-memory/surface-visible-columns"))
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials, waitForNotice: {})
        let output = Mutex<MapFrame?>(nil)
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frame in output.withLock { $0 = frame } }
        let geometry = MapGeometry(
            bounds: BlockSelection(.zero, .init(x: 1023, y: 127, z: 1023)), projection: .top, mode: .surface, plane: 0)
        let center = ColumnAddress(x: 32, z: 32)
        let left = ColumnAddress(x: 0, z: 0)
        let right = ColumnAddress(x: 1, z: 0)
        let outside = ColumnAddress(x: 64, z: 0)
        let target = BlockPosition(x: 2, y: 4, z: 3)
        let replacement = BlockPosition(x: target.x, y: 7, z: target.z)

        func tile(_ address: ColumnAddress, color: UInt32, height: Int32) -> MapOverviewColumn {
            MapOverviewColumn(
                address: address, sections: [:], surface: [UInt32](repeating: color, count: 256), heights: [Int32](repeating: height, count: 256))
        }
        func frame(_ ticket: UInt64, view: DocumentView) async throws -> MapFrame {
            output.withLock { $0 = nil }
            await map.update(geometry: geometry, view: view, revision: ticket, includeMarkers: false)
            await map.waitUntilIdle()
            return try XCTUnwrap(output.withLock { $0 })
        }

        await map.useOverview(overview)
        await overview.setLocalCenter(center)
        await overview.record(tile(left, color: 0xff00_0001, height: 4))
        await overview.record(tile(right, color: 0xff00_0002, height: 5))
        await overview.record(tile(outside, color: 0xff00_0003, height: 6))
        var view = DocumentView()
        let initial = try await frame(1, view: view)
        let recorded = await overview.statistics()
        let initialPreparation = await map.statistics()
        let initialSource = await store.statistics()
        let hit = initial.coordinates(target)
        XCTAssertNotNil(initialPreparation.rasterMilliseconds)
        XCTAssertEqual(initialPreparation.knownPixels, 512)
        XCTAssertEqual(initial.exactPosition(x: hit.x, z: hit.y), target)

        view.revision = 1
        view.pageDigests[outside] = [0: Data([1])]
        await overview.record(tile(outside, color: 0xff00_0004, height: 9))
        let reused = try await frame(2, view: view)
        let outsideMetrics = await overview.statistics()
        let reusePreparation = await map.statistics()
        let afterOutsideSource = await store.statistics()
        XCTAssertEqual(outsideMetrics.revision, recorded.revision + 1)
        XCTAssertEqual(outsideMetrics.raster?.hits, recorded.raster?.hits)
        XCTAssertEqual(outsideMetrics.raster?.builds, recorded.raster?.builds)
        XCTAssertNil(reusePreparation.rasterMilliseconds)
        XCTAssertEqual(reusePreparation.knownPixels, initialPreparation.knownPixels)
        XCTAssertEqual(afterOutsideSource.reads, initialSource.reads)
        XCTAssertEqual(afterOutsideSource.decodes, initialSource.decodes)
        XCTAssertEqual(reused.renderID, initial.renderID)
        XCTAssertEqual(reused.revision, 2)
        XCTAssertEqual(reused.documentRevision, view.revision)
        XCTAssertEqual(reused.pixels, initial.pixels)
        XCTAssertEqual(reused.depths, initial.depths)
        XCTAssertEqual(reused.known, initial.known)

        await overview.record(tile(left, color: 0xff00_0005, height: 7))
        let updated = try await frame(3, view: view)
        let visibleMetrics = await overview.statistics()
        XCTAssertNotEqual(updated.renderID, initial.renderID)
        XCTAssertNotEqual(updated.pixels, initial.pixels)
        XCTAssertEqual(updated.exactPosition(x: hit.x, z: hit.y), replacement)
        XCTAssertEqual(updated.known, initial.known)
        XCTAssertEqual(visibleMetrics.raster?.builds, (recorded.raster?.builds ?? 0) + 1)

        await overview.setLocalCenter(.init(x: TerrainRange.chunks + 3, z: center.z))
        let missing = try await frame(4, view: view)
        let missingPreparation = await map.statistics()
        XCTAssertNil(missing.exactPosition(x: hit.x, z: hit.y))
        XCTAssertEqual(missingPreparation.knownPixels, 256)
        await overview.setLocalCenter(center)
        await overview.record(tile(left, color: 0xff00_0005, height: 7))
        let restored = try await frame(5, view: view)
        XCTAssertEqual(restored.exactPosition(x: hit.x, z: hit.y), replacement)
        XCTAssertEqual(restored.pixels, updated.pixels)
        XCTAssertEqual(restored.depths, updated.depths)
        XCTAssertEqual(restored.known, updated.known)
        await map.finish()
        await overview.stop()
    }

    func testMovingTheMapCenterBackfillsAlreadyReadTerrainWithoutReadingOrDecodingAgain() async throws {
        let fixture = try CachedTerrainMapFixture()
        defer { fixture.remove() }
        try await fixture.verifyCenterRecovery()
    }

    func testReturningCameraKeepsSideProjectionColumnsAfterTheReadCacheIsEvicted() async throws {
        let fixture = try CachedTerrainMapFixture()
        defer { fixture.remove() }
        try await fixture.verifySideProjectionAfterReturn()
    }

    func testWarmTerrainCacheStillPopulatesTheLocalSurfaceWithoutMeshingAgain() async throws {
        let fixture = try CachedTerrainMapFixture()
        defer { fixture.remove() }
        try await fixture.prepareCache()
        try await fixture.verifySurface()
    }

    func testWarmTerrainFinishesWhileSurfacePreparationIsBlocked() async throws {
        let fixture = try CachedTerrainMapFixture()
        defer { fixture.remove() }
        try await fixture.prepareCache()
        let occupied = expectation(description: "Map worker occupied")
        let prepared = expectation(description: "Terrain delivered")
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in 0..<MapOverview.surfacePreparationConcurrency { gate.signal() } }
        try await fixture.verifyIndependentPreparation(occupied: occupied, prepared: prepared, gate: gate) {
            await self.fulfillment(of: [occupied], timeout: 3)
        } delivered: {
            await self.fulfillment(of: [prepared], timeout: 3)
        }
    }

    func testQueuedSurfaceRejectsTheOldViewAfterAnEdit() async throws {
        let fixture = try CachedTerrainMapFixture()
        defer { fixture.remove() }
        let occupied = expectation(description: "Map worker occupied")
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in 0..<MapOverview.surfacePreparationConcurrency { gate.signal() } }
        try await fixture.verifyLatestView(occupied: occupied, gate: gate) {
            await self.fulfillment(of: [occupied], timeout: 3)
        }
    }

    func testSurfaceBurstStaysWithinItsBudgetAndStopsWithoutPublishing() async throws {
        let fixture = try CachedTerrainMapFixture()
        defer { fixture.remove() }
        let occupied = expectation(description: "Map worker occupied")
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in 0..<MapOverview.surfacePreparationConcurrency { gate.signal() } }
        try await fixture.verifyBoundedStop(occupied: occupied, gate: gate) {
            await self.fulfillment(of: [occupied], timeout: 3)
        }
    }
}

private final class CachedTerrainMapFixture: Sendable {
    let world: URL
    let cache: URL
    let address = ColumnAddress(x: 0, z: 0)
    let materials = MaterialLibrary(
        textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(90), 120, 150, 255], count: 256).flatMap { $0 })], layers: ["stone": 0])

    init() throws {
        world = try makeTestWorld()
        cache = world.appendingPathComponent("terrain-cache")
        let entity: NBT = .compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(8), .double(17), .double(8)])])
        let data = try NBTWriter.encode(.compound(["DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [entity])]))
        try AnvilWriter.write([address: data], to: world.appendingPathComponent("entities"))
    }

    func prepareCache() async throws {
        let products = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: cache))
        let prepared = try await products.prepare(address)
        XCTAssertFalse(try XCTUnwrap(prepared).reused)
        await products.finish()
    }

    func verifyTeleportReuse() async throws {
        let store = WorldStore(world: world)
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        _ = try await store.read(address)
        await overview.waitUntilIdle()
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: 0, y: -64, z: 0), .init(x: 15, y: 319, z: 15)), projection: .top, mode: .surface, plane: 0)
        let first = await overview.project(geometry, view: DocumentView(), revision: 1)
        let expected = try XCTUnwrap(first)
        let before = await overview.statistics()
        let reads = await store.statistics()
        let snapshotRevision = await overview.historyTiles[address]?.revision
        for _ in 0..<3 {
            await store.setCartographyCenter(address.offset(80, 80))
            let away = await overview.project(geometry, view: DocumentView(), revision: 2)
            XCTAssertEqual(away?.total, 0)
            XCTAssertTrue(away?.known?.allSatisfy { $0 == 0 } == true)
            await store.setCartographyCenter(address)
            await overview.waitUntilIdle()
            let restored = await overview.project(geometry, view: DocumentView(), revision: 3)
            XCTAssertEqual(restored?.pixels, expected.pixels)
            XCTAssertEqual(restored?.depths, expected.depths)
            XCTAssertEqual(restored?.known, expected.known)
            XCTAssertEqual(restored?.textures?.indices, expected.textures?.indices)
            XCTAssertEqual(restored?.textures?.tiles.map(\.pixels), expected.textures?.tiles.map(\.pixels))
            let entities = await store.cartographyEntities([address], view: DocumentView())
            XCTAssertEqual(entities.map(\.id), ["minecraft:pig"])
        }
        let after = await overview.statistics()
        let finalReads = await store.statistics()
        let finalRevision = await overview.historyTiles[address]?.revision
        XCTAssertEqual(finalRevision, snapshotRevision)
        XCTAssertEqual(after.source.prepared, before.source.prepared)
        XCTAssertEqual(after.source.pending, 0)
        XCTAssertEqual(after.raster?.builds, before.raster?.builds)
        XCTAssertEqual(after.retained?.hits, 3)
        XCTAssertLessThanOrEqual(after.retained?.bytes ?? Int.max, 256 << 20)
        XCTAssertEqual(finalReads.reads, reads.reads)
        XCTAssertEqual(finalReads.decodes, reads.decodes)
        await overview.stop()
        let stopped = await overview.statistics()
        XCTAssertEqual(stopped.retained?.bytes, 0)
    }

    func verifyTeleportReuseAfterEdit() async throws {
        let store = WorldStore(world: world)
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        let source = try await store.documentSource(address)
        await overview.waitUntilIdle()
        let document = WorldDocument(world: world) { _ in source }
        await store.setCartographyCenter(address.offset(80, 80))
        let point = BlockPosition(x: 1, y: 15, z: 1)
        let change = try await document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        await store.updateCartography(view: change.view, affected: change.affected)
        let before = await overview.statistics()
        await store.setCartographyCenter(address)
        await overview.waitUntilIdle()
        let height = await overview.historyTiles[address]?.tile.heights?[17]
        let after = await overview.statistics()
        XCTAssertEqual(height, 14)
        XCTAssertEqual(after.source.prepared, before.source.prepared + 1)
        XCTAssertEqual(after.retained?.hits, 0)
        await overview.stop()
    }

    func verifyCenterRecovery() async throws {
        let store = WorldStore(world: world)
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        await store.setCartographyCenter(address.offset(-40, 0))
        await overview.setLocalCenter(address.offset(-40, 0))
        _ = try await store.read(address)
        let empty = await overview.historyTiles.isEmpty
        XCTAssertTrue(empty)
        let before = await store.statistics()
        await store.setCartographyCenter(address)
        await overview.waitUntilIdle()
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: 0, y: -64, z: 0), .init(x: 15, y: 319, z: 15)), projection: .top, mode: .surface, plane: 0)
        let frame = await overview.project(geometry, view: DocumentView(), revision: 1)
        XCTAssertEqual(frame?.known?.filter { $0 == 255 }.count, 256)
        XCTAssertTrue(frame?.pixels.contains { $0 != 0 } == true)
        let after = await store.statistics()
        let metrics = await overview.cachedSurfaceStatistics()
        XCTAssertEqual(after.reads, before.reads)
        XCTAssertEqual(after.decodes, before.decodes)
        XCTAssertEqual(metrics.reusedColumns, 1)
        XCTAssertEqual(metrics.reusedVolumes, 0)
        XCTAssertEqual(metrics.pending, 0)
        await overview.stop()
    }

    func verifySideProjectionAfterReturn() async throws {
        let store = WorldStore(world: world, byteLimit: 0)
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        _ = try await store.read(address)
        await store.setCartographyCenter(address.offset(80, 80))
        await store.setCartographyCenter(address)
        try await store.withTerrainRead(address) { store, read in
            XCTAssertNotNil(read.inputs)
            try await store.prepareCachedCartography(read)
        }
        await overview.waitUntilIdle()
        let output = Mutex<MapFrame?>(nil)
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frame in output.withLock { $0 = frame } }
        let side = MapGeometry(bounds: BlockSelection(.init(x: 0, y: -64, z: 0), .init(x: 15, y: 319, z: 15)), projection: .north, mode: .projection, plane: 0)
        await map.update(geometry: side, view: DocumentView(), revision: 1)
        await map.waitUntilIdle()
        let frame = try XCTUnwrap(output.withLock { $0 })
        XCTAssertEqual(frame.loaded, frame.total)
        XCTAssertTrue(frame.known?.contains(255) == true)
        let metrics = await overview.cachedSurfaceStatistics()
        XCTAssertLessThanOrEqual(metrics.prepared, 2)
        XCTAssertEqual(metrics.pending, 0)
        await map.finish()
        await overview.stop()
    }

    func verifySurface() async throws {
        let store = WorldStore(world: world)
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        let products = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: cache), store: store)
        let prepared = try await products.prepare(address)
        XCTAssertTrue(try XCTUnwrap(prepared).reused)
        let before = await store.statistics()
        XCTAssertEqual(before.decodes, 0)
        let productStats = await products.statistics()
        XCTAssertEqual(productStats.meshBuilds, 0)
        await history.waitUntilIdle()
        let retained = await store.cachedColumns([address])
        let decoded = await store.statistics()
        XCTAssertNotNil(retained[address])
        _ = try await store.read(address)
        let reused = await store.statistics()
        XCTAssertEqual(reused.decodes, decoded.decodes)
        let geometry = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: 0, y: -64, z: 0), BlockPosition(x: 15, y: 319, z: 15)), projection: .top, mode: .surface, plane: 0)
        let frame = await history.project(geometry, view: DocumentView(), revision: 1)
        XCTAssertEqual(frame?.total, 1)
        XCTAssertTrue(frame?.pixels.contains { $0 != 0 } == true)
        let after = await store.statistics()
        XCTAssertEqual(after.reads, before.reads)
        let entities = await store.cartographyEntities([address], view: DocumentView())
        XCTAssertEqual(entities.map(\.id), ["minecraft:pig"])
        let output = Mutex<MapFrame?>(nil)
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frame in output.withLock { $0 = frame } }
        await map.useOverview(history)
        await map.update(geometry: geometry, view: DocumentView(), revision: 1)
        await map.waitUntilIdle()
        XCTAssertTrue(output.withLock { $0?.hasEntityMarkers == true && $0?.entities.count == 1 })
        await map.finish()
        let stats = await history.cachedSurfaceStatistics()
        XCTAssertEqual(stats.prepared, 1)
        XCTAssertEqual(stats.failed, 0)
        XCTAssertEqual(stats.pendingBytes, 0)
        await history.stop()
        await products.finish()
    }

    func verifyIndependentPreparation(
        occupied: XCTestExpectation, prepared: XCTestExpectation, gate: DispatchSemaphore,
        started: () async -> Void, delivered: () async -> Void
    ) async throws {
        let store = WorldStore(world: world)
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        let busy = holdWorkers(history, occupied: occupied, gate: gate)
        await started()
        let products = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: cache), store: store)
        let work = Task {
            let value = try await products.prepare(address)
            prepared.fulfill()
            return value?.reused
        }
        await delivered()
        releaseWorkers(gate)
        let reused = try await work.value
        XCTAssertEqual(reused, true)
        _ = try await busy.value
        await history.waitUntilIdle()
        let stats = await history.cachedSurfaceStatistics()
        XCTAssertEqual(stats.prepared, 1)
        await history.stop()
        await products.finish()
    }

    func verifyLatestView(occupied: XCTestExpectation, gate: DispatchSemaphore, started: () async -> Void) async throws {
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let history = MapOverview(store: store, materials: materials)
        let busy = holdWorkers(history, occupied: occupied, gate: gate)
        await started()
        let source = try XCTUnwrap(AnvilReader(world: world).source(address))
        await history.offerCachedSource(MapSurfaceSource(address: address, source: source, view: DocumentView()))
        let point = BlockPosition(x: 1, y: 15, z: 1)
        let change = try await document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        await history.invalidateSurfaceSources(in: [address])
        await history.offerCachedSource(MapSurfaceSource(address: address, source: source, view: change.view))
        releaseWorkers(gate)
        _ = try await busy.value
        await history.waitUntilIdle()
        let height = await history.historyTiles[address]?.tile.heights?[17]
        XCTAssertEqual(height, 14)
        await history.stop()
    }

    func verifyBoundedStop(occupied: XCTestExpectation, gate: DispatchSemaphore, started: () async -> Void) async throws {
        let history = MapOverview(store: WorldStore(world: world), materials: materials)
        let busy = holdWorkers(history, occupied: occupied, gate: gate)
        await started()
        let source = ChunkSource(compression: 3, payload: Data(repeating: 0, count: 20 << 20))
        for x in 0..<10 { await history.offerCachedSource(MapSurfaceSource(address: address.offset(x, 0), source: source, view: DocumentView())) }
        let stats = await history.cachedSurfaceStatistics()
        XCTAssertLessThanOrEqual(stats.pendingBytes, 64 << 20)
        XCTAssertLessThanOrEqual(stats.peakPendingBytes, 64 << 20)
        XCTAssertGreaterThan(stats.dropped, 0)
        await history.stop()
        releaseWorkers(gate)
        _ = try await busy.value
        await history.waitUntilIdle()
        let tiles = await history.historyTiles
        XCTAssertTrue(tiles.isEmpty)
        let after = await history.cachedSurfaceStatistics()
        XCTAssertEqual(after.pendingBytes, 0)
    }

    private func holdWorkers(_ history: MapOverview, occupied: XCTestExpectation, gate: DispatchSemaphore) -> Task<Void, Error> {
        occupied.expectedFulfillmentCount = MapOverview.surfacePreparationConcurrency
        return Task {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<MapOverview.surfacePreparationConcurrency {
                    group.addTask {
                        try await history.compute.run {
                            occupied.fulfill()
                            gate.wait()
                        }
                    }
                }
                try await group.waitForAll()
            }
        }
    }

    private func releaseWorkers(_ gate: DispatchSemaphore) {
        for _ in 0..<MapOverview.surfacePreparationConcurrency { gate.signal() }
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}
