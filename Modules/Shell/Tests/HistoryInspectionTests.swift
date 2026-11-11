import AppKit
import Document
import Editing
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class HistoryInspectionTests: XCTestCase {
    func testReadOnlyOperationPreviewFramesWithoutChangingSourceHistoryOrRedo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 2, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(first, first), with: glass, id: UUID())
        _ = try await editing.document.fill(BlockSelection(second, second), with: dirt, id: UUID())
        await editing.refreshStatus()
        let entry = try XCTUnwrap(editing.statusModel.history.entries.last)
        editing.undo()
        await editing.waitForAction()
        let before = await editing.document.snapshot()
        let selection = editing.selectionModel.snapshot
        var framed: BlockSelection?
        session.openTools(.history)
        session.interactionHistory?.flush()
        let history = editing.statusModel.history
        XCTAssertTrue(history.entries.contains { $0.commandID == entry.commandID })
        editing.inspectHistory(entry) {
            framed = $0
            session.frameHistory($0)
        }
        await editing.historyInspectionWork.wait()
        let inspected = try XCTUnwrap(editing.historyInspection, editing.historyInspectionDetail)
        XCTAssertEqual(inspected.entry.commandID, entry.commandID)
        XCTAssertEqual(framed, inspected.bounds)
        XCTAssertNotNil(inspected.render)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(editing.selectionModel.snapshot, selection)
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        let host = NSHostingView(rootView: HistoryPanel(editing: editing, maximumRowsHeight: 260).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(targets(host).contains { $0.accessibilityHelp()?.hasPrefix("Close operation preview · Esc\n") == true })
        session.escapeWorkspace()
        XCTAssertNil(editing.historyInspection)
        XCTAssertNil(editing.inspectedHistoryEntry)
        XCTAssertEqual(editing.statusModel.history, history)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.cursor, history.cursor + 1)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testClosingOrChangingSelectionRejectsLateInspectionAndFraming() async throws {
        let materials = try TestResources.materials()
        for action in 0..<3 {
            let entered = expectation(description: "History upload entered")
            let gate = HistoryUploadGate(entered)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
                DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
            }
            let editing = EditingSession(
                document: document,
                showPreview: { geometry in
                    if geometry != nil { await gate.pause() }
                    return nil
                }
            ) { _ in }
            editing.exportMaterials = materials
            let point = BlockPosition(x: 1, y: 1, z: 1)
            _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
            await editing.refreshStatus()
            let entry = try XCTUnwrap(editing.statusModel.history.entries.first)
            let history = editing.statusModel.history
            var frames = 0
            editing.inspectHistory(entry) { _ in frames += 1 }
            let pending = try XCTUnwrap(editing.historyInspectionWork.task)
            await fulfillment(of: [entered], timeout: 5)
            if action == 0 {
                XCTAssertTrue(editing.closeHistoryInspection())
            } else if action == 1 {
                editing.choose(.init(x: 2, y: 1, z: 1), extending: false)
            } else {
                editing.retire()
            }
            await gate.release()
            await pending.value
            XCTAssertNil(editing.historyInspection)
            XCTAssertNil(editing.inspectedHistoryEntry)
            XCTAssertEqual(frames, 0)
            XCTAssertEqual(editing.statusModel.history, history)
            await editing.finish()
        }
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }
}

private actor HistoryUploadGate {
    let entered: XCTestExpectation
    private var pending: CheckedContinuation<Void, Never>?
    init(_ entered: XCTestExpectation) { self.entered = entered }
    func pause() async {
        entered.fulfill()
        await withCheckedContinuation { pending = $0 }
    }
    func release() {
        pending?.resume()
        pending = nil
    }
}
