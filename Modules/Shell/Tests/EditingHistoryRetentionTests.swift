import Document
import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@MainActor final class EditingHistoryRetentionTests: XCTestCase {
    func testRejectedOversizedSelectionKeepsTheAcceptedActionAndPreviousAttachment() async throws {
        let document = document()
        _ = try await document.fill(BlockSelection(.zero, .zero), with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
        let history = EditingHistory()
        history.reset(to: await document.history())
        let selection = EditingSelectionModel()
        let before = selection.snapshot
        selection.selected = EditingSelectionState(a: .zero)
        let after = selection.snapshot
        XCTAssertTrue(history.recordSelection(before: before, after: after, restore: selection.restore))
        let shared = NBT.bytes(Data(count: 1 << 20))
        selection.selected.entity = WorldEntity(
            id: "minecraft:pig", position: .zero, yaw: 0,
            data: .compound(["Unknown": .list(type: 7, Array(repeating: shared, count: 257))]))
        XCTAssertFalse(history.recordSelection(before: before, after: selection.snapshot) { _ in XCTFail("Rejected attachment was retained") })
        selection.restore(after)
        try await history.travel(to: 0, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
        XCTAssertEqual(selection.snapshot, before)
        XCTAssertEqual(history.cursor, 0)
        try await history.travel(to: 1, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
        XCTAssertEqual(selection.snapshot, after)
    }

    func testNewPlayerBranchReleasesDiscardedWorldSelectionButKeepsItWhileRedoIsAvailable() async throws {
        let document = document()
        _ = try await document.fill(BlockSelection(.zero, .zero), with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
        let history = EditingHistory()
        history.reset(to: await document.history())
        weak let retained = attach(to: history)
        try await history.travel(to: 0, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
        XCTAssertNotNil(retained)
        XCTAssertTrue(history.canRedo)
        var player = "B"
        history.recordPlayer("Player", identity: "player", before: "A", after: "B", snapshot: { player }) { player = $0 ? "B" : "A" }
        XCTAssertNil(retained)
        XCTAssertFalse(history.canRedo)
        history.reconcile(await document.history())
        XCTAssertEqual(history.presentation.entries.count, 1)
        try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("Player branch touched discarded world history") }
        XCTAssertEqual(player, "A")
        try await history.travel(to: 1, document: document, id: UUID()) { _ in XCTFail("Player branch restored discarded world history") }
        XCTAssertEqual(player, "B")
    }

    func testByteLimitReleasesOldSelectionAttachmentsAndKeepsTheRecentDataActions() {
        let history = EditingHistory()
        let payload = NBT.bytes(Data(count: 1 << 20))
        let entity = WorldEntity(id: "minecraft:pig", position: .zero, yaw: 0, data: .compound(["Unknown": payload]))
        var entries: [HistoryEntry] = []
        weak var first: EditingSelectionModel?
        for index in 1...129 {
            entries.append(HistoryEntry(index: index, label: "Fill", changedBlocks: 1, commandID: UUID()))
            history.reconcile(DocumentHistory(entries: entries, cursor: index))
            let selection = EditingSelectionModel()
            selection.selected = EditingSelectionState(a: .zero, entity: entity)
            XCTAssertTrue(history.recordSelection(before: selection.snapshot, after: selection.snapshot, restore: selection.restore))
            if index == 1 { first = selection }
        }
        XCTAssertNil(first)
        XCTAssertLessThan(history.presentation.entries.count, entries.count)
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)
        history.reset(to: DocumentHistory())
        XCTAssertTrue(history.presentation.entries.isEmpty)
    }

    func testSelectiveUndoReleasesTheDiscardedRedoSelection() async throws {
        let document = document()
        let history = EditingHistory()
        for x in 0..<2 {
            let point = BlockPosition(x: x, y: 0, z: 0)
            _ = try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
            history.reconcile(await document.history())
        }
        weak let retained = attach(to: history)
        try await history.travel(to: 1, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
        XCTAssertNotNil(retained)
        let first = try XCTUnwrap(history.presentation.entries.first)
        try await history.undoOnly(first, document: document, id: UUID()) { _ in history.reconcile(await document.history()) }
        XCTAssertNil(retained)
        XCTAssertFalse(history.canRedo)
    }

    func testNoOpPlayerInputKeepsRedoAndUnavailablePlayersRejectTravelBeforeAnyWorldChange() async throws {
        let history = EditingHistory()
        let document = document()
        var player = "B"
        history.recordPlayer("Player", identity: "player", before: "A", after: "B", snapshot: { player }) { player = $0 ? "B" : "A" }
        try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("Player history touched world data") }
        history.recordPlayer("No change", identity: "player", before: "A", after: "A", snapshot: { player }) { _ in XCTFail("No-op was recorded") }
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.presentation.entries.count, 1)
        history.recordPlayer("Unavailable player", identity: "other", before: "A", after: "B", snapshot: { nil }, available: { false }) { _ in
            XCTFail("Unavailable player was replayed")
        }
        do {
            try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("Unavailable player touched the world") }
            XCTFail("Unavailable player was accepted")
        } catch {}
        XCTAssertEqual(history.cursor, 1)
    }

    private func attach(to history: EditingHistory) -> EditingSelectionModel {
        let selection = EditingSelectionModel()
        XCTAssertTrue(history.recordSelection(before: selection.snapshot, after: selection.snapshot, restore: selection.restore))
        return selection
    }

    private func document() -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/history-retention"), bounds: BlockSelection(.zero, .init(x: 1, y: 0, z: 0))) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
    }
}
