import XCTest
@testable import Structura

final class PreservedRecoveryTests: XCTestCase {
    private let address = ColumnAddress(x: 0,z: 0)
    private let glass = BlockState(name: "minecraft:glass",properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt",properties: [:])

    private func document(_ world: URL) async throws -> (WorldDocument,DocumentDraft) {
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let store = WorldStore(world: world)
        let value = WorldDocument(world: world,draft: draft,persistence: .world(world),sourcesChanged: { await store.refresh($0) }) { try await store.documentSource($0) }
        try await value.restore()
        return (value,draft)
    }

    func testPreservedEditsReapplyOverTheChangedWorldAsOneUndo() async throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let (first,_) = try await document(world)
        for x in [1,2] { _ = try await first.fill(BlockSelection(BlockPosition(x: x,y: 1,z: 1),BlockPosition(x: x,y: 1,z: 1)),with: glass,id: UUID()) }
        _ = try await first.undo(id: UUID())
        let region = world.appendingPathComponent("region/r.0.0.mca")
        try FileManager.default.removeItem(at: region); try FileManager.default.copyItem(at: other.appendingPathComponent("region/r.0.0.mca"),to: region)
        let (reopened,draft) = try await document(world)
        let preserved = PreservedDrafts.list(for: draft)
        XCTAssertEqual(preserved.count,1); XCTAssertEqual(preserved.first?.actions,1)
        let edits = try await reopened.recoveryEdits(from: PreservedDrafts.load(preserved[0].file))
        XCTAssertEqual(edits.count,1); XCTAssertEqual(edits[0].selection.lower.y,0); XCTAssertEqual(edits[0].selection.upper.y,15)
        let change = try await reopened.edit(edits,label: "Recover preserved edits",id: UUID())
        let column = try await reopened.column(address)
        XCTAssertEqual(column?.sections[0]?.state(1,1,1),glass)
        XCTAssertEqual(column?.sections[0]?.state(2,1,1),dirt,"The undone draft edit does not come back")
        XCTAssertEqual(column?.sections[0]?.state(3,3,3),dirt,"Blocks changed in Minecraft stay")
        XCTAssertEqual(change.changedBlocks,1)
        try PreservedDrafts.markRecovered(preserved[0].file)
        XCTAssertTrue(PreservedDrafts.list(for: draft).isEmpty)
        _ = try await reopened.undo(id: UUID())
        let undone = try await reopened.column(address)
        XCTAssertEqual(undone?.sections[0]?.state(1,1,1),dirt)
    }
}
