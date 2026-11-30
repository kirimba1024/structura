import Document
import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@MainActor final class SelectivePlayerHistoryTests: XCTestCase {
    private final class Drafts {
        var a = "a1"
        var b = "b1"
        var shown = "b"
    }
    private func session() -> EditingSession {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        return EditingSession(document: document) { _ in }
    }
    private func record(_ editing: EditingSession, _ drafts: Drafts, a: Bool) async {
        let update: @MainActor (Bool) -> Void = { forward in
            if a { drafts.a = forward ? "a1" : "a0" } else { drafts.b = forward ? "b1" : "b0" }
        }
        drafts.shown = a ? "a" : "b"
        await editing.editHistory.recordPlayer(
            a ? "Move A" : "Move B", document: editing.document, identity: a ? "a" : "b", before: a ? "a0" : "b0", after: a ? "a1" : "b1",
            snapshot: { a ? drafts.a : drafts.b },
            selectiveChange: { update($0) }
        ) { forward in
            update(forward)
            drafts.shown = a ? "a" : "b"
        }
        editing.updateHistoryStatus()
    }

    func testPlayerInverseKeepsAnotherPlayerAndWorldWorkAndHasNormalUndoRedo() async throws {
        let editing = session()
        let drafts = Drafts()
        await editing.refreshStatus()
        await record(editing, drafts, a: true)
        let first = try XCTUnwrap(editing.statusModel.history.entries.first)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        _ = try await editing.document.fill(BlockSelection(point, point), with: glass, id: UUID())
        await editing.refreshStatus()
        await record(editing, drafts, a: false)
        editing.undoOnlyHistory(first)
        await editing.waitForAction()
        XCTAssertEqual(drafts.a, "a0")
        XCTAssertEqual(drafts.b, "b1")
        XCTAssertEqual(drafts.shown, "b")
        XCTAssertEqual(editing.statusModel.history.entries.map(\.label), ["Move A", "Fill", "Move B", "Undo Move A only"])
        let original = try XCTUnwrap(first.commandID)
        XCTAssertEqual(editing.statusModel.history.selectivelyUndoneActionIDs, [original])
        let column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), glass)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(drafts.a, "a1")
        XCTAssertTrue(editing.statusModel.history.selectivelyUndoneActionIDs.isEmpty)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(drafts.a, "a0")
        XCTAssertEqual(editing.statusModel.history.selectivelyUndoneActionIDs, [original])
        editing.changeOnlyHistory(first, direction: .redo)
        await editing.waitForAction()
        XCTAssertEqual(drafts.a, "a1")
        XCTAssertTrue(editing.statusModel.history.selectivelyUndoneActionIDs.isEmpty)
        XCTAssertEqual(editing.statusModel.history.entries.last?.label, "Redo Move A only")
        XCTAssertEqual(drafts.b, "b1")
        XCTAssertEqual(drafts.shown, "b")
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(drafts.a, "a0")
        XCTAssertEqual(editing.statusModel.history.selectivelyUndoneActionIDs, [original])
        XCTAssertEqual(drafts.shown, "b")
        await editing.finish()
    }

    func testWorldInversePreservesInterleavedPlayerActionsAndRefusesChangedPlayerDraft() async throws {
        let editing = session()
        let drafts = Drafts()
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let other = BlockPosition(x: 2, y: 1, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        _ = try await editing.document.fill(BlockSelection(point, point), with: glass, id: UUID())
        await editing.refreshStatus()
        let first = try XCTUnwrap(editing.statusModel.history.entries.first)
        await record(editing, drafts, a: true)
        let player = try XCTUnwrap(editing.statusModel.history.entries.last)
        _ = try await editing.document.fill(BlockSelection(other, other), with: glass, id: UUID())
        await editing.refreshStatus()
        editing.undoOnlyHistory(first)
        await editing.waitForAction()
        let column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(column?.sections[0]?.state(2, 1, 1), glass)
        XCTAssertEqual(drafts.a, "a1")
        XCTAssertEqual(editing.statusModel.history.cursor, 4)
        let before = editing.statusModel.history
        drafts.a = "pending"
        editing.undoOnlyHistory(player)
        await editing.waitForAction()
        XCTAssertEqual(drafts.a, "pending")
        XCTAssertEqual(editing.statusModel.history, before)
        XCTAssertTrue(editing.statusModel.historyFailure?.contains("Nothing was changed") == true)
        await editing.finish()
    }
}
