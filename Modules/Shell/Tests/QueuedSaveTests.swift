import Assets
import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Editing
@testable import Shell

@MainActor final class QueuedSaveTests: XCTestCase {
    private let point = BlockPosition(x: 1, y: 1, z: 1)
    private let glass = BlockState(name: "minecraft:glass", properties: [:])

    func testCancelWhileApplyWaitsForPreviewStopsQueuedSaveBeforeRenderingReturns() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let gate = QueuedSaveGate()
        let started = expectation(description: "Preview is rendering")
        let editing = EditingSession(
            document: fixture.document(),
            showPreview: { geometry in
                if geometry != nil {
                    started.fulfill()
                    await gate.wait()
                }
                return nil
            }
        ) { _ in }
        editing.exportMaterials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        editing.choose(point, extending: false)
        editing.materialModel.blockIdentifier = glass.identifier
        editing.propose(erase: false)
        let rendering = editing.previewWork.task
        await fulfillment(of: [started], timeout: 5)
        editing.apply()
        await Task.yield()
        editing.save()
        XCTAssertTrue(editing.busy)
        XCTAssertTrue(editing.fileBusy)
        editing.cancel()
        let cancelled = expectation(description: "Apply and queued Save stop before the preview returns")
        let waiting = Task {
            await editing.waitForAction()
            await editing.waitForAcceptedWrites()
            cancelled.fulfill()
        }
        await fulfillment(of: [cancelled], timeout: 2)
        await gate.release()
        await rendering?.value
        await waiting.value
        XCTAssertFalse(editing.busy)
        XCTAssertFalse(editing.fileBusy)
        XCTAssertTrue(editing.statusModel.fileMessage.contains("choose Save again"))
        XCTAssertNil(editing.statusModel.saveProgress)
        let state = await editing.document.status()
        let history = await editing.document.history()
        XCTAssertEqual(state.revision, 0)
        XCTAssertFalse(state.isDirty)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try fixture.root(), fixture.original[SaveWorldFixture.first])
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.canApplyPreview)
        editing.apply()
        editing.save()
        await editing.waitForAction()
        await editing.waitForAcceptedWrites()
        let accepted = await editing.document.history()
        XCTAssertEqual(accepted.entries.count, 1)
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(try fixture.root()["test:foreign"], SaveWorldFixture.typed)
        await editing.finish()
    }

    func testSaveDuringApplyAcknowledgesOnceAndWritesTheAcceptedChange() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let editing = EditingSession(document: fixture.document()) { _ in }
        let gate = QueuedSaveGate()
        let started = expectation(description: "Apply is reading")
        let point = point
        let glass = glass
        editing.perform(label: "Fill") { document, id in
            started.fulfill()
            await gate.wait()
            return try await document.fill(BlockSelection(point, point), with: glass, id: id)
        }
        await fulfillment(of: [started], timeout: 5)
        XCTAssertTrue(EditorCommand.save.enabled(in: editing))
        EditorCommand.save.perform(in: editing)
        XCTAssertTrue(editing.fileBusy)
        XCTAssertTrue(editing.hasAcceptedWrites)
        XCTAssertEqual(editing.statusModel.fileMessage, "Save queued · Waiting for the current edit…")
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        for _ in 0..<5 { editing.save() }
        XCTAssertEqual(try fixture.root(), fixture.original[SaveWorldFixture.first])
        await gate.release()
        await editing.waitForAcceptedWrites()
        await editing.waitForAction()
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertFalse(editing.fileBusy)
        XCTAssertFalse(editing.hasAcceptedWrites)
        XCTAssertEqual(editing.statusModel.saveProgress?.snapshot.outcome, .completed)
        let state = await editing.document.status()
        XCTAssertEqual(state.revision, 2)
        XCTAssertFalse(state.isDirty)
        XCTAssertEqual(editing.statusModel.message, "Fill · 1 block")
        XCTAssertNotNil(editing.statusModel.savedMessage)
        XCTAssertEqual(try fixture.root()["test:foreign"], SaveWorldFixture.typed)
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(editing.statusModel.message, "Undo Fill · 1 block")
        editing.save()
        await editing.waitForAcceptedWrites()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(editing.statusModel.message, "Undo Fill · 1 block")
        XCTAssertNotNil(editing.statusModel.savedMessage)
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        await editing.finish()
    }

    func testCancelledAndFailedApplyDoNotSaveEarlierUnsavedChanges() async throws {
        for cancelled in [false, true] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            let editing = EditingSession(document: fixture.document()) { _ in }
            let gate = QueuedSaveGate()
            _ = try await editing.document.fill(BlockSelection(point, point), with: glass, id: UUID())
            await editing.refreshStatus()
            let started = expectation(description: "Edit is held")
            editing.perform(label: "Held edit") { _, _ in
                started.fulfill()
                await gate.wait()
                try Task.checkCancellation()
                throw WorldError.invalid("Injected edit failure")
            }
            await fulfillment(of: [started], timeout: 5)
            EditorCommand.save.perform(in: editing)
            if cancelled { _ = await editing.operations.cancel(try XCTUnwrap(editing.operations.active?.id)) }
            await gate.release()
            await editing.waitForAcceptedWrites()
            await editing.waitForAction()
            XCTAssertFalse(editing.fileBusy)
            XCTAssertTrue(editing.statusModel.fileMessage.contains("choose Save again"))
            XCTAssertNil(editing.statusModel.saveProgress)
            if cancelled { XCTAssertTrue(editing.statusModel.message.contains("Cancelled")) }
            XCTAssertEqual(try fixture.root(), fixture.original[SaveWorldFixture.first])
            let state = await editing.document.status()
            XCTAssertTrue(state.isDirty)
            editing.save()
            await editing.waitForAcceptedWrites()
            XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), glass)
            await editing.finish()
        }
    }

    func testQueuedSaveCompletesWhileAcceptedSceneDeliveryIsHeld() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let input = QueuedSaveGate()
        let scene = QueuedSaveGate()
        let editing = EditingSession(document: fixture.document()) { _ in await scene.wait() }
        let started = expectation(description: "Apply is held before acceptance")
        let point = point
        let glass = glass
        editing.perform(label: "Fill") { document, id in
            started.fulfill()
            await input.wait()
            return try await document.fill(BlockSelection(point, point), with: glass, id: id)
        }
        await fulfillment(of: [started], timeout: 5)
        editing.save()
        let saved = expectation(description: "Queued save does not wait for scene delivery")
        let waiting = Task {
            await editing.waitForAcceptedWrites()
            saved.fulfill()
        }
        await input.release()
        await fulfillment(of: [saved], timeout: 5)
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertFalse(editing.fileBusy)
        await scene.release()
        await waiting.value
        await editing.waitForAction()
        await editing.finish()
    }

    func testAcceptedQueuedSaveStaysWithItsDocumentAfterRetirement() async throws {
        let fixture = try SaveWorldFixture()
        let other = try SaveWorldFixture()
        defer {
            fixture.remove()
            other.remove()
        }
        let editing = EditingSession(document: fixture.document()) { _ in }
        let gate = QueuedSaveGate()
        let accepted = expectation(description: "Document change accepted")
        let point = point
        let glass = glass
        editing.perform(label: "Fill") { document, id in
            let change = try await document.fill(BlockSelection(point, point), with: glass, id: id)
            accepted.fulfill()
            await gate.wait()
            return change
        }
        await fulfillment(of: [accepted], timeout: 5)
        editing.save()
        editing.retire()
        await gate.release()
        await editing.waitForAcceptedWrites()
        await editing.waitForAction()
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(try other.root(), other.original[SaveWorldFixture.first])
        let state = await editing.document.status()
        XCTAssertFalse(state.isDirty)
        XCTAssertFalse(editing.hasAcceptedWrites)
        await editing.finish()
    }

    func testNewDraftInputBeforeTheQueuedSaveIsKeptForReview() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let editing = EditingSession(document: fixture.document()) { _ in }
        let gate = QueuedSaveGate()
        let started = expectation(description: "Apply is held")
        let point = point
        let glass = glass
        editing.perform(label: "Fill") { document, id in
            started.fulfill()
            await gate.wait()
            return try await document.fill(BlockSelection(point, point), with: glass, id: id)
        }
        await fulfillment(of: [started], timeout: 5)
        editing.save()
        _ = editing.objectModel.drafts.install(.block(point), revision: 0, text: "{}", reload: false)
        editing.objectModel.drafts.blockText = "{Foreign:9L}"
        await gate.release()
        await editing.waitForAcceptedWrites()
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.fileMessage.contains("NBT drafts"))
        XCTAssertEqual(editing.objectModel.drafts.blockText, "{Foreign:9L}")
        XCTAssertEqual(try fixture.root(), fixture.original[SaveWorldFixture.first])
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty)
        await editing.finish()
    }

    func testFailedQueuedWriteKeepsTheEditAndAllowsAnExplicitRetry() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let editing = EditingSession(document: fixture.document()) { _ in }
        let gate = QueuedSaveGate()
        let lease = try SaveLease(document: fixture.world, isWorld: true)
        defer { lease.release() }
        let started = expectation(description: "Apply is held")
        let point = point
        let glass = glass
        editing.perform(label: "Fill") { document, id in
            started.fulfill()
            await gate.wait()
            return try await document.fill(BlockSelection(point, point), with: glass, id: id)
        }
        await fulfillment(of: [started], timeout: 5)
        editing.save()
        await gate.release()
        await editing.waitForAcceptedWrites()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.saveProgress?.snapshot.outcome, .failed)
        XCTAssertFalse(editing.fileBusy)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.canUndo)
        XCTAssertEqual(try fixture.root(), fixture.original[SaveWorldFixture.first])
        lease.release()
        editing.save()
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(editing.statusModel.saveProgress?.snapshot.outcome, .completed)
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertFalse(editing.statusModel.isDirty)
        await editing.finish()
    }

    func testQuitWaitsForSaveQueuedBehindTheCurrentApply() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        let materials = try await Task.detached { try TestResources.materials() }.value
        fixture.session.open(fixture.file, preparedMaterials: materials)
        await fixture.session.waitForOpening()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let gate = QueuedSaveGate()
        let started = expectation(description: "Apply is held before quit")
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let glass = glass
        editing.perform(label: "Fill") { document, id in
            started.fulfill()
            await gate.wait()
            return try await document.fill(BlockSelection(point, point), with: glass, id: id)
        }
        await fulfillment(of: [started], timeout: 5)
        EditorCommand.save.perform(in: session)
        XCTAssertTrue(editing.hasAcceptedWrites)
        var terminations = 0
        session.exit.terminate = { terminations += 1 }
        session.exit.quit(save: false)
        XCTAssertTrue(session.exit.busy)
        XCTAssertEqual(terminations, 0)
        await gate.release()
        await session.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), glass)
        await session.shutdown()
    }
}

private actor QueuedSaveGate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { if !open { await withCheckedContinuation { waiters.append($0) } } }
    func release() {
        open = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}
