import Concurrency
import DataEditing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class PlayerLifetimeTests: XCTestCase {
    func testResetRejectsAnOldReloadEvenWhenTheSameWorldReopens() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let gate = PlayerReadGate()
        let session = PlayerSession(load: { _ in try await gate.read() })
        session.world = scenario.world
        let old = Task { await session.reload() }
        await gate.waitUntilStarted()
        XCTAssertTrue(session.busy)
        session.reset()
        session.world = scenario.world
        XCTAssertFalse(session.busy)
        await gate.finish(.success(FileCatalog(items: [scenario.player])))
        _ = await old.value
        XCTAssertTrue(session.players.isEmpty)
        XCTAssertNil(session.selected)
        XCTAssertTrue(session.status.isEmpty)
    }

    func testAStaleReadFailureCannotOverwriteTheNewWorldOrItsBusyState() async throws {
        let first = try PlayerSaveScenario(nested: false)
        let second = try PlayerSaveScenario(nested: true)
        defer {
            first.remove()
            second.remove()
        }
        let gate = PlayerReadGate()
        let session = PlayerSession(load: { world in
            if world == first.world { return try await gate.read() }
            return FileCatalog(items: [second.player])
        })
        session.world = first.world
        let old = Task { await session.reload() }
        await gate.waitUntilStarted()
        session.reset()
        session.world = second.world
        await session.reload()
        let status = session.status
        await gate.finish(.failure(WorldError.invalid("Old world failed")))
        _ = await old.value
        XCTAssertEqual(session.players.map(\.file), [second.player.file])
        XCTAssertEqual(session.status, status)
        XCTAssertFalse(session.busy)
    }

    func testAnAcceptedPlayerSaveFinishesWithoutPublishingIntoTheNextWorld() async throws {
        let first = try PlayerSaveScenario(nested: false)
        let second = try PlayerSaveScenario(nested: true)
        defer {
            first.remove()
            second.remove()
        }
        let gate = PlayerReadGate()
        let writer = WorkPool(name: "Player save fixture", count: 1)
        let session = PlayerSession(
            load: { world in FileCatalog(items: [world == first.world ? first.player : second.player]) },
            write: { player, text in
                _ = try await gate.read()
                return try await writer.run { try PlayerStorage.save(player, SNBT.decode(text)) }
            })
        session.world = first.world
        await session.reload()
        session.text = try SNBT.encode(first.updated)
        let old = Task { await session.save() }
        await gate.waitUntilStarted()
        session.reset()
        session.world = second.world
        await session.reload()
        let status = session.status
        await gate.finish(.success(FileCatalog()))
        let published = await old.value
        XCTAssertFalse(published)
        XCTAssertEqual(session.selected?.file, second.player.file)
        XCTAssertEqual(session.status, status)
        XCTAssertFalse(session.busy)
        try first.verify()
        XCTAssertTrue(session.savedFiles.isEmpty)
        XCTAssertEqual(try Data(contentsOf: second.file), second.original)
    }
}

private actor PlayerReadGate {
    private var pending: CheckedContinuation<FileCatalog<PlayerData>, Error>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func read() async throws -> FileCatalog<PlayerData> {
        try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            let ready = waiters
            waiters = []
            for waiter in ready { waiter.resume() }
        }
    }

    func waitUntilStarted() async {
        if pending != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func finish(_ result: Result<FileCatalog<PlayerData>, Error>) {
        let continuation = pending
        pending = nil
        continuation?.resume(with: result)
    }
}
