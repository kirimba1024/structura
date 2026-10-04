import XCTest
@testable import Structura

final class WorldStoreInvalidationTests: XCTestCase {
    private enum Invalidation { case refresh, cancel, move }

    func testRefreshPreventsQueuedCartographyFromRepopulatingTheCache() async throws {
        try await verifyDiscardedCartography(.refresh)
    }

    func testCancelledCartographyCannotPopulateTheCache() async throws {
        try await verifyDiscardedCartography(.cancel)
    }

    func testMovingTheLocalRadiusRejectsLateCartography() async throws {
        try await verifyDiscardedCartography(.move)
    }

    private func verifyDiscardedCartography(_ invalidation: Invalidation) async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Cartography publication test",count: 1)
        let store = WorldStore(world: world,mapIO: pool)
        let materials = MaterialLibrary(textures: [],layers: [:])
        let history = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: nil) { _ in }
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let address = ColumnAddress(x: 0,z: 0)
        _ = try await store.inputs(address)
        let began = expectation(description: "Map worker occupied")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { began.fulfill(); gate.wait() } }
        await fulfillment(of: [began],timeout: 3)
        let pending = Task { try await store.cartographyColumns([address]) }
        for _ in 0..<300 where pool.outstanding < 2 { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(pool.outstanding,2)
        switch invalidation {
        case .refresh: await store.refresh(.world(world),affected: [address])
        case .cancel: pending.cancel()
        case .move: await store.setCartographyCenter(address.offset(TerrainRange.chunks+1,0))
        }
        gate.signal()
        try await busy.value
        do { _ = try await pending.value; XCTFail("Stale cartography returned a column") }
        catch is CancellationError {}
        let cached = await store.cachedColumns([address])
        XCTAssertTrue(cached.isEmpty)
        let sources = await store.cartographyStatistics()
        XCTAssertEqual(sources.sources,invalidation == .cancel ? 1 : 0)
        await history.stop()
    }
}
