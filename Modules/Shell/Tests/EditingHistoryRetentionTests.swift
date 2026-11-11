import Document
import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@MainActor final class EditingHistoryRetentionTests: XCTestCase {
    func testCombinedAttachmentsRespectTheLimitInEitherOrderAndKeepThePreviousStateOnRejection() async throws {
        for selectionFirst in [false, true] {
            let document = document()
            _ = try await document.fill(BlockSelection(.zero, .zero), with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
            let history = EditingHistory()
            history.reset(to: await document.history())
            let command = try XCTUnwrap(history.currentContentCommand)
            let selection = EditingSelectionModel()
            let before = selection.snapshot
            selection.selected = EditingSelectionState(a: .zero)
            let after = selection.snapshot
            let selectionBytes = editorHistorySelectionBytes(before) + editorHistorySelectionBytes(after)
            let state = RetainedEditorState()
            let bytes = (256 << 20) - selectionBytes
            if selectionFirst {
                XCTAssertTrue(history.recordSelection(before: before, after: after, restore: selection.restore))
                XCTAssertTrue(history.recordEditorState([state.change(bytes: bytes)], for: command))
            } else {
                XCTAssertTrue(history.recordEditorState([state.change(bytes: bytes + 1)], for: command))
                XCTAssertFalse(history.recordSelection(before: before, after: after, restore: selection.restore))
                XCTAssertTrue(history.recordEditorState([state.change(bytes: bytes)], for: command))
                XCTAssertTrue(history.recordSelection(before: before, after: after, restore: selection.restore))
            }
            XCTAssertFalse(history.recordEditorState([state.change(bytes: bytes + 1)], for: command))
            selection.selected.cells = [.zero]
            let larger = selection.snapshot
            XCTAssertFalse(history.recordSelection(before: before, after: larger) { _ in XCTFail("Rejected selection was retained") })
            selection.restore(after)
            try await history.travel(to: 0, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
            XCTAssertEqual(selection.snapshot, before)
            XCTAssertEqual(state.value, 0)
            XCTAssertEqual(history.cursor, 0)
            try await history.travel(to: 1, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
            XCTAssertEqual(selection.snapshot, after)
            XCTAssertEqual(state.value, 1)
            XCTAssertEqual(history.cursor, 1)
        }
    }

    func testPlayerTextsAreIncludedWhenAttachingEditorState() async throws {
        let history = EditingHistory()
        var player = "B"
        history.recordPlayer("Player", identity: "player", before: "A", after: "B", snapshot: { player }) { player = $0 ? "B" : "A" }
        let command = try XCTUnwrap(history.currentContentCommand)
        let state = RetainedEditorState()
        XCTAssertFalse(history.recordEditorState([state.change(bytes: (256 << 20) - 1)], for: command))
        XCTAssertTrue(history.recordEditorState([state.change(bytes: (256 << 20) - 2)], for: command))
        try await history.travel(to: 0, document: document(), id: UUID()) { _ in XCTFail("Player history touched the world") }
        XCTAssertEqual(player, "A")
        XCTAssertEqual(state.value, 0)
    }

    func testNewEditorOrPlayerBranchReleasesOnlyTheDiscardedWorldAttachments() async throws {
        for playerBranch in [false, true] {
            let document = document()
            _ = try await document.fill(BlockSelection(.zero, .zero), with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
            let history = EditingHistory()
            history.reset(to: await document.history())
            let retained = try attachProbes(to: history)
            try await history.travel(to: 0, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
            XCTAssertNotNil(retained.selection)
            XCTAssertNotNil(retained.editor)
            XCTAssertTrue(history.canRedo)
            var value = 1
            if playerBranch {
                history.recordPlayer("Player", identity: "player", before: "0", after: "1", snapshot: { String(value) }) { value = $0 ? 1 : 0 }
            } else {
                XCTAssertTrue(
                    history.recordEditor([EditorHistoryChange(key: "setting", label: "Setting", before: 0, after: 1, read: { value }, write: { value = $0 })]))
            }
            XCTAssertNil(retained.selection)
            XCTAssertNil(retained.editor)
            XCTAssertFalse(history.canRedo)
            history.reconcile(await document.history())
            XCTAssertEqual(history.presentation.entries.count, 1)
            try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("The new branch touched discarded world history") }
            XCTAssertEqual(value, 0)
            try await history.travel(to: 1, document: document, id: UUID()) { _ in XCTFail("The new branch restored discarded world history") }
            XCTAssertEqual(value, 1)
        }
    }

    func testTrimmingAndSelectiveWorldUndoReleaseDiscardedAttachments() async throws {
        for selective in [false, true] {
            let document = document()
            let history = EditingHistory()
            for x in 0..<2 {
                let point = BlockPosition(x: x, y: 0, z: 0)
                _ = try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
                history.reconcile(await document.history())
            }
            let retained = try attachProbes(to: history)
            if selective {
                try await history.travel(to: 1, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
                let first = try XCTUnwrap(history.presentation.entries.first)
                try await history.undoOnly(first, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
            } else {
                let state = RetainedEditorState()
                XCTAssertTrue(history.recordEditor([state.change(bytes: 256 << 20)]))
                XCTAssertEqual(history.presentation.entries.count, 1)
            }
            XCTAssertNil(retained.selection)
            XCTAssertNil(retained.editor)
            XCTAssertFalse(history.canRedo)
        }
    }

    private func attachProbes(to history: EditingHistory) throws -> RetainedHistoryProbes {
        let selection = EditingSelectionModel()
        let state = RetainedEditorState()
        let probes = RetainedHistoryProbes(selection: selection, editor: state)
        XCTAssertTrue(history.recordSelection(before: selection.snapshot, after: selection.snapshot, restore: selection.restore))
        XCTAssertTrue(history.recordEditorState([state.change()], for: try XCTUnwrap(history.currentContentCommand)))
        return probes
    }

    private func document() -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/history-retention"), bounds: BlockSelection(.zero, .init(x: 1, y: 0, z: 0))) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
    }
}

@MainActor private final class RetainedEditorState {
    var value = 1
    func change(bytes: Int = 512) -> EditorHistoryChange {
        EditorHistoryChange(key: "state", label: "State", before: 0, after: 1, estimatedBytes: bytes, read: { self.value }, write: { self.value = $0 })
    }
}

@MainActor private struct RetainedHistoryProbes {
    weak var selection: EditingSelectionModel?
    weak var editor: RetainedEditorState?
}
