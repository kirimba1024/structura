import Foundation
import XCTest
import TestSupport
import Assets
import Concurrency
import Document
import Streaming
import WorldFiles
import WorldModel

final class MapDeliveryTests: XCTestCase {
    private let address = ColumnAddress(x: 0,z: 0)
    private let materials = MaterialLibrary(textures: [],layers: [:])

    func testColdTerrainFinishesWhileSurfacePreparationIsBlocked() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),history = MapOverview(store: store,materials: materials)
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let pool = await history.compute,gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool,1)
        let products = TerrainProducts(world: world,materials: materials,store: store)
        let prepared = try await products.prepare(address)
        let result = try XCTUnwrap(prepared)
        XCTAssertFalse(result.reused)
        XCTAssertFalse(result.packet.opaque.isEmpty)
        try await waitForQueuedWork(pool,2)
        let waiting = await history.cachedSurfaceStatistics(),tiles = await history.historyTiles
        XCTAssertTrue(tiles.isEmpty); XCTAssertEqual(waiting.pending,1)
        gate.signal(); try await busy.value
        await history.waitUntilIdle()
        let ready = await history.historyTiles[address]?.tile
        XCTAssertTrue(ready?.heights?.allSatisfy { $0 == 15 } == true)
        let stats = await history.cachedSurfaceStatistics(),reads = await store.statistics()
        XCTAssertEqual(stats.prepared,1); XCTAssertEqual(stats.reusedVolumes,1)
        XCTAssertEqual(reads.decodes,1); XCTAssertEqual(stats.pendingBytes,0)
        await history.stop(); await products.finish()
    }

    func testColdColumnDoesNotWaitForTheMapActor() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),history = MapOverview(store: store,materials: materials)
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let gate = DispatchSemaphore(value: 0),entered = expectation(description: "Map actor occupied"),delivered = expectation(description: "Column delivered")
        defer { gate.signal() }
        let busy = Task { await history.holdForDeliveryTest(gate,entered: entered) }
        await fulfillment(of: [entered],timeout: 3)
        let address = address
        let read = Task {
            let column = try await store.read(address)
            delivered.fulfill()
            return column
        }
        await fulfillment(of: [delivered],timeout: 3)
        gate.signal(); await busy.value
        let column = try await read.value
        XCTAssertEqual(column?.sections[0]?.state(1,1,1).name,"minecraft:stone")
        await history.waitUntilIdle()
        let tile = await history.historyTiles[address]?.tile
        XCTAssertEqual(tile?.heights?[17],15)
        await history.stop()
    }

    func testRefreshRejectsActiveSurfaceEvenWhenReplacementHasTheSameSignature() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),history = MapOverview(store: store,materials: materials)
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let pool = await history.compute,gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool,1)
        _ = try await store.read(address)
        try await waitForQueuedWork(pool,2)
        await store.refresh(DocumentPersistence.world(world),affected: [address])
        _ = try await store.read(address)
        gate.signal(); try await busy.value
        await history.waitUntilIdle()
        let stats = await history.cachedSurfaceStatistics(),tile = await history.historyTiles[address]?.tile
        XCTAssertEqual(stats.prepared,1); XCTAssertEqual(stats.pending,0)
        XCTAssertEqual(tile?.heights?[17],15)
        await history.stop()
    }

    func testMapEditWorkDoesNotOccupyWorldReadSlots() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Blocked map update",count: 1),store = WorldStore(world: world,mapIO: pool)
        let history = MapOverview(store: store,materials: materials)
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        _ = try await store.read(address)
        await history.waitUntilIdle()
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let point = BlockPosition(x: 1,y: 15,z: 1)
        let change = try await document.fill(BlockSelection(point,point),with: .air,id: UUID())
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool,1)
        let edit = Task { await store.updateCartography(view: change.view,affected: change.affected) }
        try await waitForQueuedWork(pool,2)
        let missing = try await store.readTerrain(address.offset(1,0))
        XCTAssertNil(missing)
        gate.signal(); try await busy.value; await edit.value
        let tile = await history.historyTiles[address]?.tile
        XCTAssertEqual(tile?.heights?[17],14)
        await history.stop()
    }

    func testConcurrentDuplicateOffersShareOneBoundedSurfaceJob() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),history = MapOverview(store: store,materials: materials)
        let pool = await history.compute,gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool,1)
        let source = try XCTUnwrap(AnvilReader(world: world).source(address))
        let request = MapSurfaceSource(address: address,source: source,view: DocumentView())
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<100 { group.addTask { history.enqueueCachedSource(request) } }
        }
        try await waitForQueuedWork(pool,2)
        let pending = await history.cachedSurfaceStatistics()
        XCTAssertEqual(pending.pending,1); XCTAssertLessThanOrEqual(pending.pendingBytes,64 << 20)
        gate.signal(); try await busy.value
        await history.waitUntilIdle()
        let ready = await history.cachedSurfaceStatistics()
        XCTAssertEqual(ready.prepared,1); XCTAssertEqual(ready.pendingBytes,0)
        await history.stop()
        history.enqueueCachedSource(request)
        let stopped = await history.cachedSurfaceStatistics()
        XCTAssertEqual(stopped.pendingBytes,0)
    }

    func testMovingTheLocalRadiusRejectsThePendingSurface() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),history = MapOverview(store: store,materials: materials)
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let pool = await history.compute,gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool,1)
        _ = try await store.read(address)
        try await waitForQueuedWork(pool,2)
        await store.setCartographyCenter(address.offset(TerrainRange.chunks+3,0))
        gate.signal(); try await busy.value
        await history.waitUntilIdle()
        let tiles = await history.historyTiles,stats = await history.cachedSurfaceStatistics()
        XCTAssertTrue(tiles.isEmpty); XCTAssertEqual(stats.prepared,0); XCTAssertEqual(stats.pendingBytes,0)
        await history.stop()
    }
}

private extension MapOverview {
    func holdForDeliveryTest(_ gate: DispatchSemaphore,entered: XCTestExpectation) {
        entered.fulfill()
        gate.wait()
    }
}
