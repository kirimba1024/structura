import Synchronization
import XCTest

@testable import Structura

final class DeferredWorkTests: XCTestCase {
    func testQueueCoalescesAndBoundsPendingBytesWithoutDelayingTheCaller() async {
        let jobs = DeferredWork<String>(name: "Bounded maintenance test", countLimit: 2, byteLimit: 4)
        let started = expectation(description: "Worker occupied")
        let release = DispatchSemaphore(value: 0)
        let completed = Mutex<[Int]>([])
        jobs.enqueue("active") {
            started.fulfill()
            _ = release.wait(timeout: .now() + 5)
        }
        await fulfillment(of: [started], timeout: 2)
        jobs.enqueue("same", bytes: 2) { completed.withLock { $0.append(1) } }
        jobs.enqueue("same", bytes: 2) { completed.withLock { $0.append(2) } }
        jobs.enqueue("other", bytes: 2) { completed.withLock { $0.append(3) } }
        jobs.enqueue("new", bytes: 2) { completed.withLock { $0.append(4) } }
        XCTAssertFalse(jobs.enqueue("oversized", bytes: 5) { XCTFail("Oversized work ran") })
        release.signal()
        await jobs.waitUntilIdle()
        XCTAssertEqual(completed.withLock { $0 }, [3, 4])
    }

    func testStopDropsPendingDisposableWork() async {
        let jobs = DeferredWork<Int>(name: "Cancelled maintenance test", countLimit: 2, byteLimit: 4)
        let started = expectation(description: "Worker occupied")
        let release = DispatchSemaphore(value: 0)
        jobs.enqueue(0) {
            started.fulfill()
            _ = release.wait(timeout: .now() + 5)
        }
        await fulfillment(of: [started], timeout: 2)
        jobs.enqueue(1) { XCTFail("Cancelled cache write ran") }
        jobs.cancelPending()
        release.signal()
        await jobs.waitUntilIdle()
    }

    func testMapPublishesWhileItsDiskWriterIsBlocked() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let writes = DeferredWork<Data>(name: "Slow map disk", countLimit: 256, byteLimit: 8 << 20)
        let started = expectation(description: "Disk occupied")
        let published = expectation(description: "Map delivered")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        writes.enqueue(Data()) {
            started.fulfill()
            _ = release.wait(timeout: .now() + 5)
        }
        await fulfillment(of: [started], timeout: 2)
        let map = MapOverview(
            store: WorldStore(world: world), materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld,
            world: world, cache: world.appendingPathComponent("cache"), writes: writes
        ) { frames in if frames.first?.isComplete == true { published.fulfill() } }
        await map.start(near: ColumnAddress(x: 0, z: 0), view: DocumentView())
        await fulfillment(of: [published], timeout: 2)
        await map.waitUntilIdle()
        release.signal()
        await map.waitForCache()
        await map.stop()
    }

    func testDurableSaveFinishesWhileBackupCleanupIsBlocked() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let started = expectation(description: "Cleanup occupied")
        let saved = expectation(description: "Save delivered")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        WorldBackups.maintenance.enqueue(world) {
            started.fulfill()
            _ = release.wait(timeout: .now() + 5)
        }
        await fulfillment(of: [started], timeout: 2)
        let store = WorldStore(world: world)
        let draft = DocumentDraft(world: world, directory: world.appendingPathComponent("draft"))
        let document = WorldDocument(
            world: world, draft: draft, persistence: .world(world), sourcesChanged: { await store.refresh($0,affected: $1) }
        ) { try await store.documentSource($0) }
        try await document.restore()
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: BlockFill.air, id: UUID())
        let saving = Task {
            let result = try await document.save()
            saved.fulfill()
            return result
        }
        await fulfillment(of: [saved], timeout: 2)
        let result = try await saving.value
        XCTAssertEqual(result.label, "Saved")
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1, 1, 1), BlockFill.air)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
        release.signal()
        await WorldBackups.maintenance.waitUntilIdle()
        XCTAssertEqual(WorldBackups.list(document: world, isWorld: true, draft: draft).count, 1)
    }
}
