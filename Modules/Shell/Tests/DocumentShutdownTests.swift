import Concurrency
import DataEditing
import Formats
import Foundation
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class DocumentShutdownTests: XCTestCase {
    func testShutdownWaitsForAcceptedPlayerSaveWithEitherRenderingPolicy() async throws {
        for drain in [false, true] { try await checkShutdown(drainRendering: drain, failing: false) }
    }

    func testShutdownWaitsForAFailedAcceptedPlayerWrite() async throws {
        for drain in [false, true] { try await checkShutdown(drainRendering: drain, failing: true) }
    }

    private func checkShutdown(drainRendering: Bool, failing: Bool) async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let started = expectation(description: "Accepted player write started")
        let writerFinished = Mutex(false)
        let writer = WorkPool(name: "Held player shutdown write", count: 1)
        let players = PlayerSession(
            load: { _ in FileCatalog(items: [scenario.player]) },
            write: { player, text in
                try await writer.run {
                    started.fulfill()
                    release.wait()
                    defer { writerFinished.withLock { $0 = true } }
                    if failing { throw WorldError.invalid("Player shutdown write refused") }
                    return try PlayerStorage.save(player, SNBT.decode(text))
                }
            })
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), players: players)
        players.world = scenario.world
        await players.reload()
        players.text = try SNBT.encode(scenario.updated)
        let saving = Task { await players.save() }
        await fulfillment(of: [started], timeout: 5)
        XCTAssertTrue(players.isSaving)
        await session.maps.retire().value
        let premature = expectation(description: "Shutdown returned before its accepted write")
        premature.isInverted = true
        var shutdownFinished = false
        let closing = Task {
            await session.shutdown(drainRendering: drainRendering)
            shutdownFinished = true
            if !writerFinished.withLock({ $0 }) { premature.fulfill() }
        }
        await fulfillment(of: [premature], timeout: 0.05)
        XCTAssertFalse(shutdownFinished)
        XCTAssertTrue(players.isSaving)
        XCTAssertFalse(writerFinished.withLock { $0 })
        release.signal()
        _ = await saving.value
        await closing.value
        XCTAssertTrue(shutdownFinished)
        XCTAssertTrue(writerFinished.withLock { $0 })
        XCTAssertFalse(players.isSaving)
        XCTAssertNil(players.world)
        XCTAssertTrue(players.players.isEmpty)
        XCTAssertTrue(players.savedFiles.isEmpty)
        if failing {
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        } else {
            try scenario.verify()
        }
    }
}
