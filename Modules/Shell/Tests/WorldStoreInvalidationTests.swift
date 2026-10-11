import TestSupport
import Voxel
import Meshing
import MapsCore
import WorldModel
import Concurrency
import Formats
import Assets
import Document
import WorldFiles
import Streaming
@testable import Concurrency
@testable import WorldModel
import XCTest
@testable import Shell

final class WorldStoreInvalidationTests: XCTestCase {
    private enum Invalidation { case refresh, cancel, move }

    func testEntityRequestsAwaitAndShareThePendingTerrainRead() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Receipt handoff",count: 1)
        let store = WorldStore(world: world,io: pool)
        let gate = DispatchSemaphore(value: 0),began = expectation(description: "Reader occupied")
        defer { gate.signal() }
        let busy = Task { try await pool.run { began.fulfill(); gate.wait() } }
        await fulfillment(of: [began],timeout: 3)
        let address = ColumnAddress(x: 0,z: 0)
        let terrain = Task { try await store.source(address) }
        for _ in 0..<300 where pool.outstanding < 2 { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(pool.outstanding,2)
        let readers = (0..<16).map { _ in Task { try await store.read(address) } }
        gate.signal()
        try await busy.value
        let source = try await terrain.value
        XCTAssertNotNil(source)
        for task in readers {
            let column = try await task.value
            XCTAssertEqual(column?.address,address)
        }
        let entry = await store.entries[address],statistics = await store.statistics()
        XCTAssertTrue(entry?.entitiesLoaded == true)
        XCTAssertEqual(statistics.reads,2)
    }

    func testBatchRetentionKeepsRecentColumnsAndExactBudgetAfterReplacement() async throws {
        let page = SectionPage(y: 0,palette: [BlockState(name: "minecraft:stone",properties: [:])],indices: Array(repeating: 0,count: 4096))
        func entry(_ index: Int,sections: [Int: SectionPage]) -> WorldStoreEntry {
            var entry = WorldStoreEntry(source: nil,entities: nil,entitiesLoaded: true,touched: UInt64(index))
            entry.terrain = ChunkColumn(address: .init(x: index,z: 0),dataVersion: 3955,sections: sections,sourceBytes: 0,fingerprint: UInt32(index))
            return entry
        }
        let limit = entry(0,sections: [0:page]).bytes*2
        let store = WorldStore(world: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),byteLimit: limit)
        let values = Dictionary(uniqueKeysWithValues: (0..<6).map { (ColumnAddress(x: $0,z: 0),entry($0,sections: [0:page])) })
        await store.retain(values)
        let first = await store.entries,firstStats = await store.statistics()
        XCTAssertEqual(Set(first.keys),[ColumnAddress(x: 4,z: 0),ColumnAddress(x: 5,z: 0)])
        XCTAssertEqual(firstStats.bytes,first.values.reduce(0) { $0+$1.bytes })
        XCTAssertLessThanOrEqual(firstStats.bytes,limit)
        await store.retain([ColumnAddress(x: 5,z: 0):entry(5,sections: [:]),ColumnAddress(x: 6,z: 0):entry(6,sections: [0:page])])
        let second = await store.entries,secondStats = await store.statistics()
        XCTAssertEqual(Set(second.keys),[ColumnAddress(x: 5,z: 0),ColumnAddress(x: 6,z: 0)])
        XCTAssertEqual(secondStats.bytes,second.values.reduce(0) { $0+$1.bytes })
        XCTAssertLessThanOrEqual(secondStats.bytes,limit)
    }

    @MainActor func testUnfinishedAndCorruptChunksDoNotHideReadyTerrainOrAbortCartography() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let unfinished = ColumnAddress(x: 1,z: 0),broken = ColumnAddress(x: 2,z: 0)
        let data = try NBTWriter.encode(.compound(["DataVersion":.int(3955),"xPos":.int(1),"zPos":.int(0),"Status":.string("minecraft:carvers")]))
        try AnvilWriter.write([unfinished:data,broken:Data([255])],to: world.appendingPathComponent("region"))
        let store = WorldStore(world: world)
        let materials = MaterialLibrary(textures: [],layers: [:])
        let history = MapOverview(store: store,materials: materials)
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let ready = ColumnAddress(x: 0,z: 0)
        let prepared = try await store.inputs(ready)
        let inputs = try XCTUnwrap(prepared)
        let (column,neighbors) = try await store.neighborhood(inputs)
        XCTAssertEqual(column.address,ready)
        XCTAssertNil(neighbors[unfinished])
        _ = try await store.source(broken)
        let columns = try await store.cartographyColumns([ready,unfinished,broken])
        XCTAssertEqual(Set(columns.keys),[ready])
        let decodes = await store.cartographyStatistics().decodes
        _ = try await store.cartographyColumns([ready,unfinished,broken])
        let repeated = await store.cartographyStatistics().decodes
        XCTAssertEqual(decodes,repeated)
        var frames: [MapFrame] = []
        let map = WorldMap(store: store,materials: materials,localPresentation: true) { frames.append($0) }
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: 0,y: 0,z: 0),.init(x: 47,y: 15,z: 15)),
            projection: .north,mode: .projection,plane: 0)
        await map.update(geometry: geometry,view: DocumentView(),revision: 1)
        await map.waitUntilIdle()
        let frame = try XCTUnwrap(frames.last)
        XCTAssertTrue(frame.isComplete)
        XCTAssertTrue(frame.depths?.contains(where: { $0 >= 0 }) == true)
        XCTAssertTrue(frame.known?.contains(0) == true)
        await map.finish()
        await history.stop()
    }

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
        let history = MapOverview(store: store,materials: materials)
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
        case .refresh: await store.refresh(DocumentPersistence.world(world),affected: [address])
        case .cancel: pending.cancel()
        case .move: await store.setCartographyCenter(address.offset(TerrainRange.chunks+3,0))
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
