import AppKit
import Concurrency
import Editing
import Formats
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class OpeningLifecycleTests: XCTestCase {
    func testTwentyOpenAndCancelCyclesKeepTheCurrentDocumentAndReleasePreviousOwners() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let replacement = fixture.root.appendingPathComponent("replacement.nbt")
        try StructureFormat.write(fixture.value, to: replacement)
        let original = try Data(contentsOf: fixture.file)
        let other = try Data(contentsOf: replacement)
        await fixture.open()
        let session = fixture.session
        let materials = try XCTUnwrap(session.editing?.exportMaterials)
        let owners = NSHashTable<AnyObject>.weakObjects()
        for index in 0..<20 {
            do {
                let editing = try XCTUnwrap(session.editing)
                let renderer = session.renderer
                let revision = editing.documentRevision
                let camera = session.camera.position
                session.open(fixture.root.appendingPathComponent("cancelled.nbt"), preparedMaterials: materials)
                session.cancelOpening()
                await session.waitForOpening()
                XCTAssertTrue(session.editing === editing)
                XCTAssertTrue(session.renderer === renderer)
                XCTAssertEqual(editing.documentRevision, revision)
                XCTAssertEqual(session.camera.position, camera)
                XCTAssertNil(session.openingFailure)
                owners.add(editing)
                owners.add(editing.document)
                if let renderer { owners.add(renderer) }
                if let coordinator = session.coordinator { owners.add(coordinator) }
                owners.add(session.maps)
            }
            let file = index.isMultiple(of: 2) ? replacement : fixture.file
            session.open(file, preparedMaterials: materials)
            await session.waitForOpening()
            XCTAssertEqual(session.editing?.structure?.file, file, session.details)
            XCTAssertNil(session.openingFailure)
        }
        await session.shutdown()
        XCTAssertTrue(owners.allObjects.isEmpty, "A completed workspace retained a previous document, editor, renderer, coordinator or map")
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(try Data(contentsOf: replacement), other)
    }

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
