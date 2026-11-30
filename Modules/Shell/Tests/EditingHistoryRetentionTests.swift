import AppKit
import Document
import Editing
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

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
        await history.recordPlayer("Player", document: document, identity: "player", before: "A", after: "B", snapshot: { player }) { player = $0 ? "B" : "A" }
        XCTAssertNil(retained)
        XCTAssertFalse(history.canRedo)
        history.reconcile(await document.history())
        XCTAssertEqual(history.presentation.entries.count, 1)
        try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("Player branch touched discarded world history") }
        XCTAssertEqual(player, "A")
        try await history.travel(to: 1, document: document, id: UUID()) { _ in XCTFail("Player branch restored discarded world history") }
        XCTAssertEqual(player, "B")
    }

    func testRevertingThePlayerAndSavingTheWorldKeepsAbandonedRedoOutOfBothHistories() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let dialogs = WindowDialogs { _, complete in complete(.alertFirstButtonReturn) }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), dialogs: dialogs)
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let document = editing.document
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 2, y: 1, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        _ = try await document.fill(BlockSelection(first, first), with: glass, id: UUID())
        _ = try await document.fill(BlockSelection(second, second), with: dirt, id: UUID())
        await editing.refreshStatus()
        let world = await document.history()
        let kept = try XCTUnwrap(world.entries.first?.commandID)
        let discarded = try XCTUnwrap(world.entries.last?.commandID)
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.canRedo)

        await session.players.loadIfNeeded()
        await session.players.choose(scenario.player.id)
        session.openPlayerDataEditor(tab: .nbt)
        _ = try XCTUnwrap(session.playerSaveContext)
        session.players.text = try SNBT.encode(scenario.updated)
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertTrue(session.players.hasUnsavedChanges)
        XCTAssertFalse(editing.statusModel.canRedo)
        let branched = await document.history()
        XCTAssertEqual(branched.entries.compactMap(\.commandID), [kept])

        session.sheet = .players
        await session.revertPlayerChanges()
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        session.showWorkspace(.scene)
        XCTAssertEqual(session.saveOwner, .document)
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(editing.statusModel.history.entries.compactMap(\.commandID), [kept])
        XCTAssertFalse(editing.statusModel.canRedo)
        XCTAssertFalse(editing.statusModel.history.entries.contains { $0.commandID == discarded })
        let saved = try AnvilReader(world: scenario.world).read(first.column)
        XCTAssertEqual(saved?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(saved?.sections[0]?.state(2, 1, 1).name, "minecraft:stone")

        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.canRedo)
        let undone = try await document.column(first.column)
        XCTAssertEqual(undone?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        EditorCommand.redo.perform(in: session)
        await editing.waitForAction()
        let redone = try await document.column(first.column)
        XCTAssertEqual(redone?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(redone?.sections[0]?.state(2, 1, 1).name, "minecraft:stone")
        XCTAssertFalse(editing.statusModel.canRedo)
        await session.shutdown()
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
        await history.recordPlayer("Player", document: document, identity: "player", before: "A", after: "B", snapshot: { player }) { player = $0 ? "B" : "A" }
        try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("Player history touched world data") }
        await history.recordPlayer("No change", document: document, identity: "player", before: "A", after: "A", snapshot: { player }) { _ in
            XCTFail("No-op was recorded")
        }
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.presentation.entries.count, 1)
        await history.recordPlayer(
            "Unavailable player", document: document, identity: "other", before: "A", after: "B", snapshot: { nil }, available: { false }
        ) { _ in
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
