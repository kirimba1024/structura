import Document
import Editing
import Foundation
import WorldModel
import XCTest

@MainActor final class TypedPlayerHistoryTests: XCTestCase {
    func testSameTextWithDifferentListTypesHasUndoRedoAndSelectiveInverse() async throws {
        let history = EditingHistory()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/typed-player-history")) { _ in nil }
        let before = EditingHistory.PlayerSnapshot(text: "{empty:[]}", value: .compound(["empty": .list(type: 4, [])]))
        let after = EditingHistory.PlayerSnapshot(text: before.text, value: .compound(["empty": .list(type: 2, [])]))
        var current = after
        await history.recordPlayer("Restore inventory", document: document, identity: "player", before: before, after: after, snapshot: { _ in current }) {
            current = $0 ? after : before
        }
        XCTAssertTrue(history.canUndo)
        let entry = try XCTUnwrap(history.presentation.entries.first)
        try await history.travel(to: 0, document: document, id: UUID()) { _ in }
        XCTAssertEqual(current, before)
        try await history.travel(to: 1, document: document, id: UUID()) { _ in }
        XCTAssertEqual(current, after)
        try await history.undoOnly(entry, document: document, id: UUID()) { _ in }
        XCTAssertEqual(current, before)
        XCTAssertEqual(history.presentation.entries.count, 2)
        try await history.travel(to: 1, document: document, id: UUID()) { _ in }
        XCTAssertEqual(current, after)
        try await history.travel(to: 2, document: document, id: UUID()) { _ in }
        XCTAssertEqual(current, before)
    }

    func testAChangedTypedDraftWithTheSameTextRefusesHistoryBeforeMutation() async throws {
        let history = EditingHistory()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/typed-player-history")) { _ in nil }
        let before = EditingHistory.PlayerSnapshot(text: "{empty:[]}", value: .list(type: 4, []))
        let after = EditingHistory.PlayerSnapshot(text: before.text, value: .list(type: 2, []))
        let pending = EditingHistory.PlayerSnapshot(text: before.text, value: .list(type: 8, []))
        var current = after
        await history.recordPlayer("Restore inventory", document: document, identity: "player", before: before, after: after, snapshot: { _ in current }) {
            current = $0 ? after : before
        }
        let entry = try XCTUnwrap(history.presentation.entries.first)
        current = pending
        do {
            try await history.travel(to: 0, document: document, id: UUID()) { _ in }
            XCTFail("Typed input cannot be overwritten by a text-only freshness match")
        } catch { XCTAssertTrue(error.localizedDescription.contains("player data changed")) }
        do {
            try await history.undoOnly(entry, document: document, id: UUID()) { _ in }
            XCTFail("Selective Undo must check typed input too")
        } catch { XCTAssertTrue(error.localizedDescription.contains("pending input")) }
        XCTAssertEqual(current, pending)
        XCTAssertEqual(history.cursor, 1)
        XCTAssertEqual(history.presentation.entries.count, 1)
    }

    func testTravelValidatesTheTypedChainForSeveralActionsOfOnePlayer() async throws {
        let history = EditingHistory()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/typed-player-history")) { _ in nil }
        let states = [4, 2, 8].map { EditingHistory.PlayerSnapshot(text: "{empty:[]}", value: .list(type: UInt8($0), [])) }
        var current = states[0]
        for index in 0..<2 {
            current = states[index + 1]
            await history.recordPlayer(
                "Restore inventory", document: document, identity: "player", before: states[index], after: states[index + 1], snapshot: { _ in current }
            ) {
                current = states[$0 ? index + 1 : index]
            }
        }
        try await history.travel(to: 0, document: document, id: UUID()) { _ in }
        XCTAssertEqual(current, states[0])
        try await history.travel(to: 2, document: document, id: UUID()) { _ in }
        XCTAssertEqual(current, states[2])
    }
}
