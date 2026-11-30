import Assets
import Document
import Editing
import Meshing
import Streaming
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class EditingCancellationTests: XCTestCase {
    @MainActor func testRepeatedReplacementsKeepTheCurrentPreviewWhenOlderUploadsFail() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let began = (0..<20).map { expectation(description: "Preview \($0) reached its upload") }
        let uploads = Mutex(0)
        let gate = DelayedPreview()
        defer { Task { await gate.release() } }
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                guard let geometry else { return nil }
                let index = uploads.withLock { value in
                    let index = value
                    value += 1
                    return index
                }
                if index < began.count {
                    began[index].fulfill()
                    await gate.wait()
                    throw WorldError.invalid("Older preview upload failed")
                }
                return PreparedPreview(origin: geometry.origin)
            }
        ) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        var pending: [Task<Void, Never>] = []
        for index in 0..<20 {
            let point = BlockPosition(x: 1 + index % 2, y: 1, z: 1)
            editing.replacePreview(
                .edit(RegionEdit(selection: BlockSelection(point, point), state: .air), label: "Older request \(index)"), accepting: editing.previewDataInput)
            pending.append(try XCTUnwrap(editing.previewWork.task))
            await fulfillment(of: [began[index]], timeout: 5)
        }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.replacePreview(
            .edit(RegionEdit(selection: BlockSelection(point, point), state: .air), label: "Current request"), accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        let command = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
        let detail = editing.previewDetail
        await gate.release()
        for task in pending { await task.value }
        XCTAssertEqual(uploads.withLock { $0 }, 21)
        XCTAssertEqual(editing.presentedPreview?.proposal.label, "Current request")
        XCTAssertEqual(editing.presentedPreview?.edit?.identifier, command)
        XCTAssertEqual(editing.presentedPreview?.generation, editing.previewGeneration)
        XCTAssertEqual(editing.previewDetail, detail)
        XCTAssertNil(editing.previewFailure)
        XCTAssertTrue(editing.canApplyPreview)
        editing.cancel()
        XCTAssertNil(editing.presentedPreview)
        XCTAssertNil(editing.previewFailure)
        XCTAssertEqual(editing.previewDetail, "")
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        await editing.finish()
    }

    @MainActor func testRetirementWaitsForAnAcceptedPlayerHistoryWriteWithoutDrainingRendering() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/history-retirement")) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        let gate = HistoryWriteGate()
        defer { Task { await gate.release() } }
        let writing = expectation(description: "History write accepted")
        let closing = expectation(description: "Retirement started")
        var value = "B"
        var events: [String] = []
        await editing.editHistory.recordPlayer("Player change", document: document, identity: "player", before: "A", after: "B", snapshot: { value }) {
            forward in
            writing.fulfill()
            await gate.wait()
            value = forward ? "B" : "A"
            events.append("accepted")
        }
        editing.undo()
        await fulfillment(of: [writing], timeout: 5)
        let finishing = Task {
            closing.fulfill()
            await editing.finish(drainRendering: false)
            events.append("finished")
        }
        await fulfillment(of: [closing], timeout: 5)
        await Task.yield()
        XCTAssertTrue(events.isEmpty)
        await gate.release()
        await finishing.value
        XCTAssertEqual(events, ["accepted", "finished"])
        XCTAssertEqual(value, "A")
    }

    @MainActor func testNoOpAndUndoDoNotReportUnsavedChanges() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let editing = try await editor(world)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let selection = BlockSelection(point, point)
        editing.perform { document, id in
            try await document.fill(selection, with: BlockState(name: "minecraft:stone", properties: [:]), id: id)
        }
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(editing.statusModel.message, "No change")
        editing.perform { document, id in
            try await document.fill(selection, with: BlockState(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.isDirty)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(editing.statusModel.message, "Undo Fill · 1 block")
        await editing.finish()
    }

    @MainActor func testCancelDiscardsPreparationAfterDocumentReadHasFinished() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let editing = try await editor(world)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let area = BlockSelection(point, point)
        editing.choose(point, extending: false)
        let began = expectation(description: "Calculation after reading")
        let cancelled = expectation(description: "Cancel returns before calculation")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        editing.prepareProposal("Prepare") { value, check in
            began.fulfill()
            release.wait()
            try check()
            return EditProposal.placement(PlacementPlan(clipboard: value, origin: area.lower))
        }
        await fulfillment(of: [began], timeout: 5)
        let state = await editing.document.status()
        XCTAssertFalse(state.busy)
        editing.cancel()
        let waiting = Task {
            await editing.waitForAction()
            cancelled.fulfill()
        }
        await fulfillment(of: [cancelled], timeout: 2)
        release.signal()
        await waiting.value
        _ = try await editing.files.run { true }
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.busy)
        XCTAssertEqual(editing.statusModel.message, "Prepare cancelled")
        let final = await editing.document.status()
        XCTAssertFalse(final.isDirty)
        XCTAssertFalse(final.canUndo)
        await editing.finish()
    }

    @MainActor func testImmediateCancelCannotStartMovePreviewLater() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let editing = try await editor(world)
        editing.choose(BlockPosition(x: 1, y: 1, z: 1), extending: false)
        editing.copy(.move)
        editing.cancel()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.clipboard)
        XCTAssertFalse(editing.placement.followsCursor)
        XCTAssertFalse(editing.busy)
        await editing.finish()
    }

    @MainActor func testCheckingPendingActionsKeepsTheVisiblePreview() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) {
            try await store.documentSource($0)
        }
        let published = Mutex<[Bool]>([])
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                published.withLock { $0.append(geometry != nil) }
                return nil
            }
        ) { _ in }
        editing.choose(BlockPosition(x: 1, y: 1, z: 1), extending: false)
        editing.propose(erase: false)
        await editing.previewWork.task?.value
        let before = published.withLock { $0 }
        await editing.settleCurrentAction()
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(published.withLock { $0 }, before)
        editing.placement.followsCursor = true
        await editing.finish(drainRendering: false)
        XCTAssertFalse(editing.placement.followsCursor)
    }

    @MainActor func testCancelledPreviewCannotRestoreItsDescriptionAfterRendering() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) {
            try await store.documentSource($0)
        }
        let began = expectation(description: "Preview reached the renderer")
        let gate = DelayedPreview()
        defer { Task { await gate.release() } }
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil {
                    began.fulfill()
                    await gate.wait()
                }
                return nil
            }
        ) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        editing.choose(BlockPosition(x: 1, y: 1, z: 1), extending: false)
        editing.propose(erase: true)
        let rendering = editing.previewWork.task
        await fulfillment(of: [began], timeout: 5)
        editing.cancel()
        await gate.release()
        await rendering?.value
        await editing.previewWork.task?.value
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.previewDetail, "")
        await editing.finish()
    }

    @MainActor private func editor(_ world: URL) async throws -> EditingSession {
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) {
            try await store.documentSource($0)
        }
        return EditingSession(document: document) { _ in }
    }
}

private actor HistoryWriteGate {
    private var released = false
    private var waiting: CheckedContinuation<Void, Never>?

    func wait() async {
        if released { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func release() {
        released = true
        waiting?.resume()
        waiting = nil
    }
}

private actor DelayedPreview {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var released = false

    func wait() async {
        if !released { await withCheckedContinuation { waiters.append($0) } }
    }

    func release() {
        released = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}
