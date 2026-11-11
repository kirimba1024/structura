import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class DocumentHistoryTests: XCTestCase {
    func testSelectiveUndoKeepsLaterCellsThroughSaveReopenAndUndoRedo() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        try await fill(document, 1, glass)
        let history = await document.history()
        let first = try XCTUnwrap(history.entries.first?.commandID)
        try await fill(document, 2, dirt)
        _ = try await document.save()
        let revision = await document.revision
        _ = try await document.undoOnly(first, revision: revision, id: UUID())
        _ = try await document.save()
        let reopened = try await self.document(world)
        let saved = try await states(reopened)
        XCTAssertEqual(saved, [stone, dirt, stone])
        _ = try await document.undo(id: UUID())
        let undone = try await states(document)
        XCTAssertEqual(undone, [glass, dirt, stone])
        _ = try await document.redo(id: UUID())
        let redone = try await states(document)
        XCTAssertEqual(redone, [stone, dirt, stone])
    }
    private let address = ColumnAddress(x: 0, z: 0)
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])

    private func document(_ world: URL) async throws -> WorldDocument {

        let store = WorldStore(world: world)
        let value = WorldDocument(world: world, persistence: DocumentPersistence.world(world), sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        return value
    }

    private func fill(_ document: WorldDocument, _ x: Int, _ state: BlockState) async throws {
        let p = BlockPosition(x: x, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(p, p), with: state, id: UUID())
    }

    private func states(_ document: WorldDocument) async throws -> [BlockState?] {
        let column = try await document.column(address)
        return (1...3).map { column?.sections[0]?.state($0, 1, 1) }
    }

    func testTravelToAnyStateIsOneSessionAction() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        try await fill(document, 1, glass)
        try await fill(document, 2, glass)
        try await fill(document, 3, dirt)
        var history = await document.history()
        XCTAssertEqual(history.entries.map(\.label), ["Fill", "Fill", "Fill"])
        XCTAssertEqual(history.entries.map(\.index), [1, 2, 3])
        XCTAssertEqual(history.cursor, 3)
        XCTAssertEqual(history.savedCursor, 0)
        let revision = await document.status().revision
        let back = try await document.travel(to: 1, id: UUID())
        XCTAssertEqual(back.label, "Undo 2 actions")
        XCTAssertEqual(back.changedBlocks, 2)
        XCTAssertEqual(back.revision, revision + 1)
        XCTAssertEqual(back.affected, Set([address] + address.neighbors))
        let undone = try await states(document)
        XCTAssertEqual(undone, [glass, stone, stone])
        history = await document.history()
        XCTAssertEqual(history.cursor, 1)
        XCTAssertEqual(history.entries.count, 3)

        let reopened = try await self.document(world)
        let restored = await reopened.history()
        XCTAssertEqual(restored.cursor, 0)
        XCTAssertTrue(restored.entries.isEmpty)
        let forward = try await document.travel(to: 3, id: UUID())
        XCTAssertEqual(forward.label, "Redo 2 actions")
        let redone = try await states(document)
        XCTAssertEqual(redone, [glass, glass, dirt])
        let unchanged = try await document.travel(to: 3, id: UUID())
        XCTAssertEqual(unchanged.changedBlocks, 0)
        do {
            _ = try await document.travel(to: 7, id: UUID())
            XCTFail("Missing history state accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("no longer exists")) }
        let single = try await document.undo(id: UUID())
        XCTAssertEqual(single.label, "Undo Fill")
        let again = try await document.redo(id: UUID())
        XCTAssertEqual(again.label, "Redo Fill")
    }

    func testSavedMarkerFollowsSaveAndLeavesWithDroppedRedoBranch() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        try await fill(document, 1, glass)
        try await fill(document, 2, glass)
        _ = try await document.save()
        var history = await document.history()
        XCTAssertEqual(history.savedCursor, 2)
        _ = try await document.undo(id: UUID())
        history = await document.history()
        XCTAssertEqual(history.savedCursor, 2)
        XCTAssertEqual(history.cursor, 1)
        let reopened = try await self.document(world)
        history = await reopened.history()
        XCTAssertEqual(history.savedCursor, 0)
        XCTAssertTrue(history.entries.isEmpty)
        try await fill(document, 3, dirt)
        history = await document.history()
        XCTAssertNil(history.savedCursor)
        XCTAssertEqual(history.entries.count, 2)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        let fresh = await reopened.status()
        XCTAssertFalse(fresh.isDirty)
    }

    func testClearRetainsUnsavedBlocksAndCanSaveThemWithoutTheirUndoCommands() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        try await fill(document, 1, glass)
        let before = await document.status()
        let view = await document.snapshot()
        let history = try await document.clearHistory(revision: before.revision, id: UUID())
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(history.savedCursor)
        let status = await document.status()
        let current = await document.snapshot()
        XCTAssertTrue(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.canRedo)
        XCTAssertEqual(status.revision, before.revision)
        XCTAssertEqual(current.stateDigest, view.stateDigest)
        let reopened = try await self.document(world)
        let disk = try await states(reopened)
        XCTAssertEqual(disk, [stone, stone, stone])
        _ = try await document.save()
        let saved = try await self.document(world)
        let written = try await states(saved)
        XCTAssertEqual(written, [glass, stone, stone])
        let savedHistory = await document.history()
        XCTAssertEqual(savedHistory.savedCursor, 0)
        try await fill(document, 2, dirt)
        _ = try await document.undo(id: UUID())
        let undone = try await states(document)
        XCTAssertEqual(undone, [glass, stone, stone])
    }

    func testClearAfterSaveRemovesRedoAndKeepsTheSavedMarkerOnTheNewStart() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        try await fill(document, 1, glass)
        _ = try await document.save()
        try await fill(document, 2, dirt)
        _ = try await document.undo(id: UUID())
        let before = await document.status()
        XCTAssertTrue(before.canRedo)
        XCTAssertFalse(before.isDirty)
        let history = try await document.clearHistory(revision: before.revision, id: UUID())
        XCTAssertEqual(history.savedCursor, 0)
        XCTAssertTrue(history.entries.isEmpty)
        let status = await document.status()
        let current = try await states(document)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canRedo)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(current, [glass, stone, stone])
    }
}
