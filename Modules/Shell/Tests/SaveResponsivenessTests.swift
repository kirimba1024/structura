import Document
import Editing
import Formats
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class SaveResponsivenessTests: XCTestCase {
    @MainActor func testSaveCompletionDoesNotWaitForSceneRefresh() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let gate = SaveRefreshGate()
        let document = WorldDocument(
            world: world, persistence: DocumentPersistence.world(world),
            sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        let editing = EditingSession(document: document) { _ in await gate.wait() }
        let saved = expectation(description: "Save finishes before refresh")
        let started = ProcessInfo.processInfo.systemUptime
        let task = Task {
            try await editing.saveAccepted()
            saved.fulfill()
        }
        await fulfillment(of: [saved], timeout: 2)
        XCTAssertEqual(editing.statusModel.saveProgress?.snapshot.outcome, .completed)
        XCTAssertFalse(editing.statusModel.isDirty)
        print("SAVE_UI no wait for blocked scene refresh: \((ProcessInfo.processInfo.systemUptime-started)*1000) ms")
        await gate.release()
        try await task.value
    }

    func testSavingOneColumnKeepsOtherDecodedColumnsReady() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let template = try XCTUnwrap(AnvilReader(world: world).read(.init(x: 0, z: 0)))
        let other = ChunkColumn(address: .init(x: 1, z: 0), dataVersion: 3955, sections: template.sections, sourceBytes: 0, fingerprint: 0)
        let payload = try NBTWriter.encode(AnvilWriter.emptyRoot(other, dimension: "minecraft:overworld", height: .overworld))
        try AnvilWriter.write([other.address: payload], to: world.appendingPathComponent("region"))
        let store = WorldStore(world: world)
        let document = WorldDocument(
            world: world, persistence: DocumentPersistence.world(world),
            sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
        _ = try await store.read(.init(x: 0, z: 0))
        _ = try await store.read(other.address)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        _ = try await document.save()
        let before = await store.statistics()
        _ = try await store.read(other.address)
        let after = await store.statistics()
        XCTAssertEqual(after.reads, before.reads)
        XCTAssertEqual(after.decodes, before.decodes)
        let cached = await store.cachedColumns([other.address])
        XCTAssertNotNil(cached[other.address])
    }

    @MainActor func testQuitFinishesAPendingExitSaveWithoutStartingAnother() async throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        var calls = 0
        session.exit.terminate = { calls += 1 }
        session.exit.request()
        session.exit.saveFiles()
        XCTAssertTrue(session.exit.busy)
        session.exit.quit()
        XCTAssertEqual(calls, 0)
        await session.exit.waitForSaving()
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(session.closing)
        XCTAssertTrue(session.exit.closed)
        await Task.yield()
        XCTAssertEqual(calls, 1)
    }
}

private actor SaveRefreshGate {
    private var released = false
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
