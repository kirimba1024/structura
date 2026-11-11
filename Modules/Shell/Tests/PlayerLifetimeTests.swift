import Concurrency
import DataEditing
import Document
import Formats
import Meshing
import Synchronization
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

    func testPreviousWorldSaveCannotClearTheCurrentSaveForTheSamePlayerID() async throws {
        for failed in [false, true] {
            let first = try PlayerSaveScenario(nested: false)
            let second = try PlayerSaveScenario(nested: false)
            defer {
                first.remove()
                second.remove()
            }
            XCTAssertEqual(first.player.id, second.player.id)
            let oldGate = PlayerReadGate()
            let currentGate = PlayerReadGate()
            let writer = WorkPool(name: "Overlapping world saves", count: 1)
            let session = PlayerSession(
                load: { world in FileCatalog(items: [world == first.world ? first.player : second.player]) },
                write: { player, text in
                    _ = try await (player.file == first.player.file ? oldGate : currentGate).read()
                    return try await writer.run { try PlayerStorage.save(player, SNBT.decode(text)) }
                })
            session.world = first.world
            await session.reload()
            session.text = try SNBT.encode(first.updated)
            let old = Task { await session.save() }
            await oldGate.waitUntilStarted()
            session.world = second.world
            await session.reload()
            session.text = try SNBT.encode(second.updated)
            let current = Task { try await session.saveAll() }
            await currentGate.waitUntilStarted()
            let status = session.status
            await oldGate.finish(failed ? .failure(WorldError.invalid("Old write failed")) : .success(FileCatalog()))
            let oldPublished = await old.value
            XCTAssertFalse(oldPublished)
            XCTAssertTrue(session.busy)
            XCTAssertTrue(session.isSaving)
            XCTAssertEqual(session.selected?.file, second.player.file)
            XCTAssertEqual(session.status, status)
            let premature = expectation(description: "Duplicate save must wait for the current write")
            premature.isInverted = true
            let released = Mutex(false)
            let duplicate = Task {
                let result = await session.save(second.player.id)
                if !released.withLock({ $0 }) { premature.fulfill() }
                return result
            }
            await fulfillment(of: [premature], timeout: 0.02)
            released.withLock { $0 = true }
            await currentGate.finish(.success(FileCatalog()))
            try await current.value
            let duplicateSaved = await duplicate.value
            XCTAssertTrue(duplicateSaved)
            await session.waitForSaving()
            XCTAssertFalse(session.isSaving)
            XCTAssertFalse(session.busy)
            XCTAssertFalse(session.hasUnsavedChanges)
            XCTAssertEqual(session.savedFiles, [SavedFileChange(file: second.file)])
            try second.verify()
            if failed { XCTAssertEqual(try Data(contentsOf: first.file), first.original) } else { try first.verify() }
        }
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
