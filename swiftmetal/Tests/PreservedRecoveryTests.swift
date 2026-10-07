import XCTest
@testable import Structura

final class PreservedRecoveryTests: XCTestCase {
    func testAnUnreadablePreservedDraftIsReportedAndKept() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let directory = draft.file.deletingLastPathComponent().appendingPathComponent("Preserved")
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        let broken = directory.appendingPathComponent(draft.file.deletingPathExtension().lastPathComponent+"-broken.json")
        let bytes = Data("damaged history".utf8)
        try bytes.write(to: broken)
        let catalog = PreservedDrafts.catalog(for: draft)
        XCTAssertTrue(catalog.items.isEmpty)
        XCTAssertEqual(catalog.issues.map { $0.file.lastPathComponent },[broken.lastPathComponent])
        let issue = try XCTUnwrap(catalog.issues.first)
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: issue.file.path,andPath: broken.path))
        XCTAssertFalse(issue.message.isEmpty)
        XCTAssertEqual(try Data(contentsOf: broken),bytes)
        XCTAssertThrowsError(try PreservedDrafts.catalog(for: draft,check: { throw CancellationError() }))
    }

    private let address = ColumnAddress(x: 0,z: 0)
    private let glass = BlockState(name: "minecraft:glass",properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt",properties: [:])

    private func document(_ world: URL) async throws -> (WorldDocument,DocumentDraft) {
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let store = WorldStore(world: world)
        let value = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world),sourcesChanged: { await store.refresh($0,affected: $1) }) { try await store.documentSource($0) }
        try await value.restore()
        return (value,draft)
    }

    func testPreservedEditsReapplyOverTheChangedWorldAsOneUndo() async throws {
        let world = try makeTestWorld(),other = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let (first,_) = try await document(world)
        for x in [1,2] { _ = try await first.fill(BlockSelection(BlockPosition(x: x,y: 1,z: 1),BlockPosition(x: x,y: 1,z: 1)),with: glass,id: UUID()) }
        _ = try await first.undo(id: UUID())
        let (external,_) = try await document(other)
        for p in [BlockPosition(x: 2,y: 1,z: 1),BlockPosition(x: 3,y: 3,z: 3)] {
            _ = try await external.fill(BlockSelection(p,p),with: dirt,id: UUID())
        }
        _ = try await external.save()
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
        XCTAssertEqual(undone?.sections[0]?.state(1,1,1),BlockState(name: "minecraft:stone",properties: [:]))
        XCTAssertEqual(undone?.sections[0]?.state(2,1,1),dirt)
    }

    func testConflictingBlockLeavesWorldAndPreservedDraftUnchanged() async throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let (first,_) = try await document(world),p = BlockPosition(x: 1,y: 1,z: 1)
        _ = try await first.fill(BlockSelection(p,p),with: glass,id: UUID())
        let region = world.appendingPathComponent("region/r.0.0.mca"),external = try Data(contentsOf: other.appendingPathComponent("region/r.0.0.mca"))
        try external.write(to: region)
        let (reopened,draft) = try await document(world),item = try XCTUnwrap(PreservedDrafts.list(for: draft).first)
        let preserved = try Data(contentsOf: item.file)
        do {
            _ = try await reopened.recoveryEdits(from: PreservedDrafts.load(item.file))
            XCTFail("Conflicting recovery was offered")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Recovery conflict at block 1, 1, 1"),error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: region),external)
        XCTAssertEqual(try Data(contentsOf: item.file),preserved)
        let status = await reopened.status()
        XCTAssertFalse(status.isDirty); XCTAssertFalse(status.canUndo); XCTAssertFalse(status.busy)
    }

    func testRecoveryUsesTheLastSavedRevisionAndKeepsLaterExternalChanges() async throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let (first,draft) = try await document(world),p = BlockPosition(x: 1,y: 1,z: 1),q = BlockPosition(x: 2,y: 1,z: 1)
        _ = try await first.fill(BlockSelection(p,p),with: glass,id: UUID())
        _ = try await first.save()
        _ = try await first.fill(BlockSelection(q,q),with: glass,id: UUID())
        let preserved = try XCTUnwrap(draft.read()?.archive)
        let (external,_) = try await document(other)
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        _ = try await external.fill(BlockSelection(q,q),with: stone,id: UUID())
        _ = try await external.save()
        try Data(contentsOf: other.appendingPathComponent("region/r.0.0.mca")).write(to: world.appendingPathComponent("region/r.0.0.mca"))
        let (reopened,_) = try await document(world),edits = try await reopened.recoveryEdits(from: preserved)
        _ = try await reopened.edit(edits,label: "Recover",id: UUID())
        let recovered = try await reopened.column(address)
        XCTAssertEqual(recovered?.sections[0]?.state(1,1,1),dirt,"Already saved glass must not overwrite the later external dirt")
        XCTAssertEqual(recovered?.sections[0]?.state(2,1,1),glass)
    }

    func testUndoOfASavedEditIsListedAndRecovered() async throws {
        let world = try makeTestWorld(),other = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let (first,_) = try await document(world),p = BlockPosition(x: 1,y: 1,z: 1),q = BlockPosition(x: 2,y: 1,z: 1)
        _ = try await first.fill(BlockSelection(p,p),with: glass,id: UUID())
        _ = try await first.save()
        _ = try await first.undo(id: UUID())
        let (external,_) = try await document(other)
        _ = try await external.fill(BlockSelection(p,p),with: glass,id: UUID())
        _ = try await external.fill(BlockSelection(q,q),with: dirt,id: UUID())
        _ = try await external.save()
        try Data(contentsOf: other.appendingPathComponent("region/r.0.0.mca")).write(to: world.appendingPathComponent("region/r.0.0.mca"))
        let (reopened,draft) = try await document(world),item = try XCTUnwrap(PreservedDrafts.list(for: draft).first)
        XCTAssertEqual(item.actions,1)
        let edits = try await reopened.recoveryEdits(from: PreservedDrafts.load(item.file))
        _ = try await reopened.edit(edits,label: "Recover",id: UUID())
        let recovered = try await reopened.column(address)
        XCTAssertEqual(recovered?.sections[0]?.state(1,1,1),BlockState(name: "minecraft:stone",properties: [:]))
        XCTAssertEqual(recovered?.sections[0]?.state(2,1,1),dirt)
        _ = try await reopened.undo(id: UUID())
        let undone = try await reopened.column(address)
        XCTAssertEqual(undone?.sections[0]?.state(1,1,1),glass)
    }
}
