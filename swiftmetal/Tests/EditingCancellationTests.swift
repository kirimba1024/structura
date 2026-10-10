import XCTest
import Synchronization
@testable import Structura

final class EditingCancellationTests: XCTestCase {
    @MainActor func testNoOpAndUndoDoNotReportUnsavedChanges() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let editing = try await editor(world)
        let point = BlockPosition(x: 1,y: 1,z: 1),selection = BlockSelection(point,point)
        editing.perform { document,id in
            try await document.fill(selection,with: BlockState(name: "minecraft:stone",properties: [:]),id: id)
        }
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.message.contains("No unsaved changes"),editing.statusModel.message)
        editing.perform { document,id in
            try await document.fill(selection,with: BlockState(name: "minecraft:glass",properties: [:]),id: id)
        }
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.isDirty)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.message.contains("No unsaved changes"),editing.statusModel.message)
        await editing.finish()
    }

    @MainActor func testCancelDiscardsPreparationAfterDocumentReadHasFinished() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let editing = try await editor(world)
        let point = BlockPosition(x: 1,y: 1,z: 1),area = BlockSelection(point,point)
        editing.choose(point,extending: false)
        let began = expectation(description: "Calculation after reading")
        let cancelled = expectation(description: "Cancel returns before calculation")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        editing.prepareProposal("Prepare") { value,check in
            began.fulfill()
            release.wait()
            try check()
            return EditProposal.placement(PlacementPlan(clipboard: value,origin: area.lower))
        }
        await fulfillment(of: [began],timeout: 5)
        let state = await editing.document.status()
        XCTAssertFalse(state.busy)
        editing.cancel()
        let waiting = Task { await editing.waitForAction(); cancelled.fulfill() }
        await fulfillment(of: [cancelled],timeout: 2)
        release.signal()
        await waiting.value
        _ = try await editing.files.run { true }
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.busy)
        XCTAssertEqual(editing.statusModel.message,"Prepare cancelled")
        let final = await editing.document.status()
        XCTAssertFalse(final.isDirty)
        XCTAssertFalse(final.canUndo)
        await editing.finish()
    }

    @MainActor func testImmediateCancelCannotStartMovePreviewLater() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let editing = try await editor(world)
        editing.choose(BlockPosition(x: 1,y: 1,z: 1),extending: false)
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
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) {
            try await store.documentSource($0)
        }
        try await document.restore()
        let published = Mutex<[Bool]>([])
        let editing = EditingSession(document: document,showPreview: { geometry,_ in published.withLock { $0.append(geometry != nil) }; return nil }) { _ in }
        editing.choose(BlockPosition(x: 1,y: 1,z: 1),extending: false)
        editing.propose(erase: false)
        await editing.previewWork.task?.value
        let before = published.withLock { $0 }
        await editing.settleCurrentAction()
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(published.withLock { $0 },before)
        editing.placement.followsCursor = true
        await editing.finish(persistSelection: false)
        XCTAssertFalse(editing.placement.followsCursor)
    }

    @MainActor func testCancelledPreviewCannotRestoreItsDescriptionAfterRendering() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) {
            try await store.documentSource($0)
        }
        try await document.restore()
        let began = expectation(description: "Preview reached the renderer"),gate = DelayedPreview()
        defer { Task { await gate.release() } }
        let editing = EditingSession(document: document,showPreview: { geometry,_ in
            if geometry != nil { began.fulfill(); await gate.wait() }
            return nil
        }) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        editing.choose(BlockPosition(x: 1,y: 1,z: 1),extending: false)
        editing.propose(erase: true)
        let rendering = editing.previewWork.task
        await fulfillment(of: [began],timeout: 5)
        editing.cancel()
        await gate.release()
        await rendering?.value
        await editing.previewWork.task?.value
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.previewDetail,"")
        await editing.finish()
    }

    @MainActor private func editor(_ world: URL) async throws -> EditingSession {
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) {
            try await store.documentSource($0)
        }
        try await document.restore()
        return EditingSession(document: document) { _ in }
    }
}

private actor DelayedPreview {
    private var waiter: CheckedContinuation<Void,Never>?
    private var released = false

    func wait() async {
        if !released { await withCheckedContinuation { waiter = $0 } }
    }

    func release() { released = true; waiter?.resume(); waiter = nil }
}
