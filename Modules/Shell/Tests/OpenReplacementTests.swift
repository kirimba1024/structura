import AppKit
import Concurrency
import DataEditing
import Document
import Editing
import Formats
import Meshing
import Rendering
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class OpenReplacementTests: XCTestCase {
    @MainActor private final class Answer {
        var value = NSApplication.ModalResponse.alertSecondButtonReturn
        var count = 0
        var panels = 0
        var dialogs: WindowDialogs {
            WindowDialogs { [self] sheet, reply in
                if sheet is NSSavePanel {
                    panels += 1
                    reply(.cancel)
                } else {
                    count += 1
                    reply(value)
                }
            }
        }
    }

    private struct Snapshot {
        let digest: Data
        let history: DocumentHistory
        let nbt: String
        let draftRevision: UInt64
    }

    func testFailedShortcutAndRetryKeepAcceptedEditsAndNBTInput() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        let session = try await open(fixture, dialogs: answer.dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: true)
        let before = await snapshot(editing)
        let renderer = session.renderer
        let source = try Data(contentsOf: fixture.file)
        let replacement = fixture.root.appendingPathComponent("broken.nbt")
        let broken = Data([1, 2, 3])
        try broken.write(to: replacement)
        session.chooseShortcut(replacement)
        try await wait { session.openingFailure != nil && session.openingStage == nil }
        await session.waitForOpening()
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        XCTAssertEqual(answer.count, 1)
        let firstFailure = try XCTUnwrap(session.openingFailure?.id)
        session.retryOpening()
        await session.waitForOpening()
        XCTAssertNotEqual(session.openingFailure?.id, firstFailure)
        XCTAssertEqual(answer.count, 2)
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        XCTAssertEqual(try Data(contentsOf: replacement), broken)
        await session.shutdown()
    }

    func testCancelledQueuedShortcutKeepsAcceptedEditsAndNBTInput() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        let setup = WorkPool(name: "Held replacement", count: 1)
        let session = try await open(fixture, dialogs: answer.dialogs, setup: setup)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: true)
        let before = await snapshot(editing)
        let renderer = session.renderer
        let source = try Data(contentsOf: fixture.file)
        let replacement = fixture.root.appendingPathComponent("replacement.nbt")
        try StructureFormat.write(fixture.value, to: replacement)
        let replacementBytes = try Data(contentsOf: replacement)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let occupied = expectation(description: "Replacement worker is held")
        let holding = Task {
            try await setup.run {
                occupied.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 3)
        session.chooseShortcut(replacement)
        try await wait { setup.outstanding == 2 }
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        session.cancelOpening()
        gate.signal()
        try await holding.value
        await session.waitForOpening()
        XCTAssertEqual(answer.count, 1)
        XCTAssertNil(session.openingFailure)
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        XCTAssertEqual(try Data(contentsOf: replacement), replacementBytes)
        await session.shutdown()
    }

    func testVariantAndResourceReloadFailuresKeepTheCurrentWork() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        let options = try LaunchOptions(["--no-cache", "--assets", fixture.root.appendingPathComponent("missing-client.jar").path])
        let session = try await open(fixture, dialogs: answer.dialogs, options: options)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: true)
        let before = await snapshot(editing)
        let renderer = session.renderer
        let source = try Data(contentsOf: fixture.file)
        for (index, action) in ["palette", "packs", "client"].enumerated() {
            session.dismissOpeningFailure()
            switch action {
            case "palette": session.chooseStructureView(paletteIndex: 99)
            case "packs":
                session.resourcePacks = [fixture.root.appendingPathComponent("old-pack.zip")]
                session.clearResourcePacks()
            default: session.useInstalledClient()
            }
            try await wait { session.openingFailure != nil && session.openingStage == nil }
            await session.waitForOpening()
            XCTAssertEqual(answer.count, index + 1)
            try await assertRetained(session, editing: editing, renderer: renderer, before: before)
            XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        }
        await session.shutdown()
    }

    func testFailedAndCancelledReplacementKeepUnsavedPlayerDrafts() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let answer = Answer()
        let setup = WorkPool(name: "Player replacement", count: 1)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), dialogs: answer.dialogs, setup: setup)
        defer { session.stop() }
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        try await makeDirty(editing, nbt: false)
        await session.players.reload()
        await session.players.choose(scenario.player.id)
        session.players.text = try SNBT.encode(scenario.updated)
        XCTAssertTrue(session.players.hasUnacceptedInput)
        let playerText = session.players.text
        let playerRevision = session.players.revision
        let before = await snapshot(editing)
        let renderer = session.renderer
        let region = scenario.world.appendingPathComponent("region/r.0.0.mca")
        let regionBytes = try Data(contentsOf: region)
        for cancelled in [false, true] {
            let replacement = scenario.world.appendingPathComponent(cancelled ? "replacement.nbt" : "broken.nbt")
            if cancelled {
                try StructureFormat.write(
                    BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: []), to: replacement)
            } else {
                try Data([1, 2, 3]).write(to: replacement)
            }
            session.dismissOpeningFailure()
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            var holding: Task<Void, Error>?
            if cancelled {
                let occupied = expectation(description: "Player replacement worker is held")
                holding = Task {
                    try await setup.run {
                        occupied.fulfill()
                        gate.wait()
                    }
                }
                await fulfillment(of: [occupied], timeout: 3)
            }
            session.chooseShortcut(replacement)
            if cancelled {
                try await wait { setup.outstanding == 2 }
                session.cancelOpening()
                gate.signal()
                try await holding?.value
            } else {
                try await wait { session.openingFailure != nil && session.openingStage == nil }
            }
            await session.waitForOpening()
            try await assertRetained(session, editing: editing, renderer: renderer, before: before)
            XCTAssertEqual(session.players.text, playerText)
            XCTAssertEqual(session.players.revision, playerRevision)
            XCTAssertTrue(session.players.hasUnacceptedInput)
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
            XCTAssertEqual(try Data(contentsOf: region), regionBytes)
        }
        XCTAssertEqual(answer.count, 2)
        await session.shutdown()
    }

    func testCancelAndSuccessfulDontSaveReplacementRetireOnlyTheReadyOwner() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        let setup = WorkPool(name: "Successful replacement", count: 1)
        let session = try await open(fixture, dialogs: answer.dialogs, setup: setup)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        let before = await snapshot(editing)
        let renderer = session.renderer
        let source = try Data(contentsOf: fixture.file)
        answer.value = .alertThirdButtonReturn
        let cancelled = await session.confirmClose(replacing: true)
        XCTAssertFalse(cancelled)
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        answer.value = .alertSecondButtonReturn
        let replacement = fixture.root.appendingPathComponent("replacement.nbt")
        try StructureFormat.write(fixture.value, to: replacement)
        let replacementBytes = try Data(contentsOf: replacement)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let occupied = expectation(description: "Successor preparation is held")
        let holding = Task {
            try await setup.run {
                occupied.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 3)
        session.chooseShortcut(replacement)
        try await wait { setup.outstanding == 2 }
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        gate.signal()
        try await holding.value
        await session.waitForOpening()
        XCTAssertNil(session.openingFailure, session.details)
        XCTAssertEqual(session.editing?.structure?.file, replacement)
        XCTAssertFalse(session.editing === editing)
        XCTAssertTrue(editing.retired)
        XCTAssertEqual(answer.count, 2)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        XCTAssertEqual(try Data(contentsOf: replacement), replacementBytes)
        await session.shutdown()
    }

    func testSaveBeforeAFailedReplacementKeepsTheSavedHistory() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        answer.value = .alertFirstButtonReturn
        let session = try await open(fixture, dialogs: answer.dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        let before = await editing.document.history()
        let replacement = fixture.root.appendingPathComponent("broken.nbt")
        let broken = Data([1, 2, 3])
        try broken.write(to: replacement)
        session.chooseShortcut(replacement)
        try await wait { session.openingFailure != nil && session.openingStage == nil }
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        let state = await editing.document.status()
        let history = await editing.document.history()
        XCTAssertFalse(state.isDirty)
        XCTAssertTrue(state.canUndo)
        XCTAssertEqual(history.entries, before.entries)
        XCTAssertEqual(history.cursor, before.cursor)
        XCTAssertEqual(answer.count, 1)
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(.zero), .air)
        XCTAssertEqual(saved.state(.init(x: 1, y: 0, z: 0))?.name, "minecraft:glass")
        XCTAssertEqual(try Data(contentsOf: replacement), broken)
        await session.shutdown()
    }

    func testFileChooserAndReplacementConfirmationCancelKeepAReadyPreview() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        answer.value = .alertThirdButtonReturn
        let session = try await open(fixture, dialogs: answer.dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 0, z: 0)))
        editing.blockTransform.rotate(around: .y, quarters: 1, from: .identity, in: editing)
        await editing.blockTransform.waitUntilIdle()
        let preview = try XCTUnwrap(editing.preview)
        let before = await snapshot(editing)
        let chosen = await session.chooseFile(NSSavePanel())
        XCTAssertNil(chosen)
        XCTAssertEqual(answer.panels, 1)
        XCTAssertEqual(editing.preview?.selection, preview.selection)
        let closing = await session.confirmClose(replacing: true)
        XCTAssertFalse(closing)
        XCTAssertEqual(answer.count, 1)
        XCTAssertEqual(editing.preview?.selection, preview.selection)
        try await assertRetained(session, editing: editing, renderer: session.renderer, before: before)
        await session.shutdown()
    }

    func testChangedDocumentRejectsAStaleReplacementAnswer() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let shown = expectation(description: "Replacement confirmation is held")
        var reply: WindowDialogs.Completion?
        let dialogs = WindowDialogs { _, completion in
            reply = completion
            shown.fulfill()
        }
        let session = try await open(fixture, dialogs: dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        let confirming = Task { await session.confirmClose(replacing: true) }
        await fulfillment(of: [shown], timeout: 3)
        let point = BlockPosition(x: 2, y: 0, z: 0)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .air, id: UUID())
        let before = await snapshot(editing)
        reply?(.alertSecondButtonReturn)
        let accepted = await confirming.value
        XCTAssertFalse(accepted)
        try await assertRetained(session, editing: editing, renderer: session.renderer, before: before)
        await session.shutdown()
    }

    private func open(
        _ fixture: EditorFeedbackFixture, dialogs: WindowDialogs, setup: WorkPool = WorkPool(name: "Replacement setup", count: 1), options: LaunchOptions? = nil
    ) async throws -> DocumentSession {
        let session = DocumentSession(options: options ?? fixture.session.options, dialogs: dialogs, setup: setup)
        session.open(fixture.file, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        return session
    }

    private func makeDirty(_ editing: EditingSession, nbt: Bool) async throws {
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: .air, id: UUID())
        let point = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: UUID())
        await editing.refreshStatus()
        if nbt {
            let chest = BlockPosition(x: 5, y: 1, z: 5)
            editing.choose(chest, extending: false)
            await editing.waitForSelection()
            editing.inspectBlock()
            await editing.waitForDataChange()
            let root = try SNBT.decode(editing.objectModel.objectNBT)
            editing.objectModel.objectNBT = try SNBT.encode(NBTPath("CustomChest").replacing(in: root, with: .long(9_007_199_254_740_993)))
            XCTAssertTrue(editing.objectModel.drafts.isDirty)
        }
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty)
        XCTAssertTrue(state.canUndo)
    }

    private func snapshot(_ editing: EditingSession) async -> Snapshot {
        Snapshot(
            digest: await editing.document.snapshot().stateDigest, history: await editing.document.history(), nbt: editing.objectModel.objectNBT,
            draftRevision: editing.objectModel.drafts.revision)
    }

    private func assertRetained(_ session: DocumentSession, editing: EditingSession, renderer: MetalRenderer?, before: Snapshot) async throws {
        XCTAssertTrue(session.editing === editing)
        XCTAssertTrue(session.renderer === renderer)
        XCTAssertFalse(editing.retired)
        let digest = await editing.document.snapshot().stateDigest
        let history = await editing.document.history()
        XCTAssertEqual(digest, before.digest)
        XCTAssertEqual(history, before.history)
        XCTAssertEqual(editing.objectModel.objectNBT, before.nbt)
        XCTAssertEqual(editing.objectModel.drafts.revision, before.draftRevision)
        let status = await editing.document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(condition(), "The requested replacement did not reach its expected stage")
    }
}
