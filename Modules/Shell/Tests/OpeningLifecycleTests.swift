import AppKit
import Concurrency
import Editing
import Formats
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class OpeningLifecycleTests: XCTestCase {
    func testCancelReplacementAndShutdownRejectAnOlderQueuedRead() async throws {
        for action in ["cancel", "replace", "shutdown"] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let setup = WorkPool(name: "Held document opening", count: 1)
            let session = DocumentSession(options: fixture.session.options, setup: setup)
            defer { session.stop() }
            let materials = try TestResources.materials()
            session.open(fixture.file, preparedMaterials: materials)
            await session.waitForOpening()
            let previous = try XCTUnwrap(session.editing, session.details)
            let renderer = session.renderer
            let camera = AsyncTestCheckpoint(session.camera.position)
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let occupied = expectation(description: "The setup worker is occupied")
            let holding = Task {
                try await setup.run {
                    occupied.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [occupied], timeout: 2)
            session.open(fixture.root.appendingPathComponent("missing.nbt"), preparedMaterials: materials)
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while setup.outstanding < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
            XCTAssertEqual(setup.outstanding, 2, "The earlier read must be queued before " + action)
            let staleLoading = try XCTUnwrap(session.loading)
            let replacement = fixture.root.appendingPathComponent("replacement.nbt")
            switch action {
            case "replace":
                try StructureFormat.write(fixture.value, to: replacement)
                session.open(replacement, preparedMaterials: materials)
                XCTAssertEqual(session.openingName, replacement.lastPathComponent)
            case "shutdown": await session.shutdown()
            default: session.cancelOpening()
            }
            XCTAssertEqual(staleLoading.snapshot.outcome, .cancelled)
            release.signal()
            try await holding.value
            await session.waitForOpening()
            XCTAssertNil(session.openingStage)
            XCTAssertNil(session.openingFailure)
            XCTAssertFalse(session.issues.issues.contains { $0.text.contains("Unable to open missing.nbt") })
            if action == "replace" {
                XCTAssertEqual(session.editing?.structure?.file, replacement)
                XCTAssertFalse(session.editing === previous)
            } else {
                XCTAssertTrue(session.editing === previous)
                XCTAssertTrue(session.renderer === renderer)
                XCTAssertEqual(session.camera.position, camera.value)
            }
            await session.shutdown()
        }
    }

    func testChangingDocumentRejectsAPendingRetryConfirmation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let shown = expectation(description: "Retry asks about the current edits")
        var completion: WindowDialogs.Completion?
        var confirmations = 0
        let dialogs = WindowDialogs { _, callback in
            confirmations += 1
            completion = callback
            shown.fulfill()
        }
        let session = DocumentSession(options: fixture.session.options, dialogs: dialogs)
        defer { session.stop() }
        let materials = try TestResources.materials()
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: .air, id: UUID())
        session.open(fixture.root.appendingPathComponent("missing.nbt"), preparedMaterials: materials)
        await session.waitForOpening()
        XCTAssertNotNil(session.openingFailure)
        session.retryOpening()
        session.retryOpening()
        await fulfillment(of: [shown], timeout: 2)
        let replacement = fixture.root.appendingPathComponent("replacement.nbt")
        try StructureFormat.write(fixture.value, to: replacement)
        session.open(replacement, preparedMaterials: materials)
        completion?(.alertSecondButtonReturn)
        await session.waitForOpening()
        XCTAssertEqual(confirmations, 1)
        XCTAssertEqual(session.editing?.structure?.file, replacement)
        XCTAssertNil(session.openingFailure)
        let previous = await editing.document.status()
        XCTAssertTrue(previous.isDirty, "A late Retry confirmation must not discard the previous edits")
        await session.shutdown()
    }
}
