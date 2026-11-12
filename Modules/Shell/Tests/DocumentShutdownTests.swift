import Concurrency
import DataEditing
import Formats
import Foundation
import Rendering
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Editing
@testable import Shell

@MainActor final class DocumentShutdownTests: XCTestCase {
    func testShutdownWaitsForAcceptedPlayerSaveWithEitherRenderingPolicy() async throws {
        for drain in [false, true] { try await checkShutdown(drainRendering: drain, failing: false) }
    }

    func testShutdownWaitsForAFailedAcceptedPlayerWrite() async throws {
        for drain in [false, true] { try await checkShutdown(drainRendering: drain, failing: true) }
    }

    func testFullShutdownAfterFastShutdownFinishesTheRetainedRenderer() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let renderer = try XCTUnwrap(session.renderer)
        let output = fixture.root.appendingPathComponent("unsubmitted.png")
        await renderer.capture(to: output)
        await session.shutdown(drainRendering: false)
        var report = try await rendererReport(renderer)
        XCTAssertEqual(report["capture_pending"] as? Bool, true)
        await session.shutdown()
        report = try await rendererReport(renderer)
        XCTAssertEqual(report["capture_pending"] as? Bool, false)
        XCTAssertEqual(report["gpu_in_flight"] as? Int, 0)
        await renderer.capture(to: output)
        await session.shutdown()
        report = try await rendererReport(renderer)
        XCTAssertEqual(report["capture_pending"] as? Bool, false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testConcurrentFastAndFullShutdownWaitForOneAcceptedDocumentWrite() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let renderer = try XCTUnwrap(session.renderer)
        let original = try Data(contentsOf: fixture.file)
        let output = fixture.root.appendingPathComponent("accepted.bin")
        let unsubmitted = fixture.root.appendingPathComponent("unsubmitted.png")
        let writes = Mutex(0)
        let started = expectation(description: "The document write was accepted")
        let gate = ExecutionGate()
        defer { Task { await gate.release() } }
        let files = editing.files
        editing.operations.startFile(
            work: {
                started.fulfill()
                await gate.wait()
                try await files.run {
                    try Data([1, 2, 3]).write(to: output)
                    writes.withLock { $0 += 1 }
                }
            }, completed: { _ in XCTFail("A retired write published a result") })
        await fulfillment(of: [started], timeout: 5)
        await renderer.capture(to: unsubmitted)
        let closing = expectation(description: "Fast shutdown begins before the draining requests")
        let premature = expectation(description: "No shutdown returns before its accepted write")
        premature.isInverted = true
        let fast = Task {
            closing.fulfill()
            await session.shutdown(drainRendering: false)
            if writes.withLock({ $0 }) == 0 { premature.fulfill() }
        }
        await fulfillment(of: [closing], timeout: 2)
        XCTAssertTrue(session.closing)
        let first = Task {
            await session.shutdown()
            if writes.withLock({ $0 }) == 0 { premature.fulfill() }
        }
        let second = Task {
            await session.shutdown()
            if writes.withLock({ $0 }) == 0 { premature.fulfill() }
        }
        await fulfillment(of: [premature], timeout: 0.05)
        XCTAssertTrue(editing.fileBusy)
        await gate.release()
        await fast.value
        await first.value
        await second.value
        XCTAssertFalse(editing.fileBusy)
        XCTAssertEqual(writes.withLock { $0 }, 1)
        XCTAssertEqual(try Data(contentsOf: output), Data([1, 2, 3]))
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        let report = try await rendererReport(renderer)
        XCTAssertEqual(report["capture_pending"] as? Bool, false)
        XCTAssertEqual(report["gpu_in_flight"] as? Int, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: unsubmitted.path))
    }

    private func rendererReport(_ renderer: MetalRenderer) async throws -> [String: Any] {
        let data = await renderer.report()
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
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
