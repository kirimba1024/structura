import XCTest
@testable import Structura

final class DocumentHistoryTests: XCTestCase {
    private let address = ColumnAddress(x: 0,z: 0)
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt",properties: [:])

    private func document(_ world: URL) async throws -> WorldDocument {
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        let store = WorldStore(world: world)
        let value = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world),sourcesChanged: { await store.refresh($0,affected: $1) }) { try await store.documentSource($0) }
        try await value.restore()
        return value
    }

    private func fill(_ document: WorldDocument,_ x: Int,_ state: BlockState) async throws {
        let p = BlockPosition(x: x,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(p,p),with: state,id: UUID())
    }

    private func states(_ document: WorldDocument) async throws -> [BlockState?] {
        let column = try await document.column(address)
        return (1...3).map { column?.sections[0]?.state($0,1,1) }
    }

    func testTravelToAnyStateIsOneDurableAction() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        try await fill(document,1,glass); try await fill(document,2,glass); try await fill(document,3,dirt)
        var history = await document.history()
        XCTAssertEqual(history.entries.map(\.label),["Fill","Fill","Fill"])
        XCTAssertEqual(history.entries.map(\.index),[1,2,3])
        XCTAssertEqual(history.cursor,3); XCTAssertEqual(history.savedCursor,0)
        let revision = await document.status().revision
        let back = try await document.travel(to: 1,id: UUID())
        XCTAssertEqual(back.label,"Undo 2 actions"); XCTAssertEqual(back.changedBlocks,2)
        XCTAssertEqual(back.revision,revision+1)
        XCTAssertEqual(back.affected,Set([address]+address.neighbors))
        let undone = try await states(document)
        XCTAssertEqual(undone,[glass,stone,stone])
        history = await document.history()
        XCTAssertEqual(history.cursor,1); XCTAssertEqual(history.entries.count,3)

        let reopened = try await self.document(world)
        let restored = await reopened.history()
        XCTAssertEqual(restored.cursor,1)
        let forward = try await reopened.travel(to: 3,id: UUID())
        XCTAssertEqual(forward.label,"Redo 2 actions")
        let redone = try await states(reopened)
        XCTAssertEqual(redone,[glass,glass,dirt])
        let unchanged = try await reopened.travel(to: 3,id: UUID())
        XCTAssertEqual(unchanged.changedBlocks,0)
        do { _ = try await reopened.travel(to: 7,id: UUID()); XCTFail("Missing history state accepted") }
        catch { XCTAssertTrue(error.localizedDescription.contains("no longer exists")) }
        let single = try await reopened.undo(id: UUID())
        XCTAssertEqual(single.label,"Undo Fill")
        let again = try await reopened.redo(id: UUID())
        XCTAssertEqual(again.label,"Redo Fill")
    }

    func testSavedMarkerFollowsSaveAndLeavesWithDroppedRedoBranch() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        try await fill(document,1,glass); try await fill(document,2,glass)
        _ = try await document.save()
        var history = await document.history()
        XCTAssertEqual(history.savedCursor,2)
        _ = try await document.undo(id: UUID())
        history = await document.history()
        XCTAssertEqual(history.savedCursor,2); XCTAssertEqual(history.cursor,1)
        let reopened = try await self.document(world)
        history = await reopened.history()
        XCTAssertEqual(history.savedCursor,2)
        try await fill(reopened,3,dirt)
        history = await reopened.history()
        XCTAssertNil(history.savedCursor); XCTAssertEqual(history.entries.count,2)
        let status = await reopened.status()
        XCTAssertTrue(status.isDirty)
    }
}
