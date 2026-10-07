import XCTest
@testable import Structura

final class RecoveryGrowthTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])

    private func world() throws -> URL {
        let root = try makeTestWorld()
        let metadata = NBT.compound(["Data":.compound(["DataVersion":.int(3955)])])
        try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: root.appendingPathComponent("level.dat"))
        return root
    }

    private func document(_ url: URL,_ name: String,structure: StructureSource? = nil) async throws -> (WorldDocument,DocumentDraft) {
        let store = WorldStore(world: url,structure: structure),draft = DocumentDraft(file: url.deletingLastPathComponent().appendingPathComponent(name+".json"))
        let document = WorldDocument(world: url,draft: draft,bounds: structure?.bounds,persistence: structure.map(DocumentPersistence.structure) ?? DocumentPersistence.world(url),
            sourcesChanged: { await store.refresh($0,affected: $1) }) { try await store.documentSource($0) }
        try await document.restore()
        return (document,draft)
    }

    func testCreatedChunkAndBlocksRecoverAsOneUndoIncludingSaveAndReopen() async throws {
        let root = try world()
        defer { try? FileManager.default.removeItem(at: root) }
        let (first,draft) = try await document(root,"first-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: draft.file) }
        let p = BlockPosition(x: -1,y: 70,z: 33),box = BlockSelection(p,p)
        _ = try await first.createColumns(box,id: UUID())
        _ = try await first.fill(box,with: glass,id: UUID())
        let (current,currentDraft) = try await document(root,"current-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: currentDraft.file) }
        let plan = try await current.recoveryPlan(from: XCTUnwrap(draft.read()?.archive))
        XCTAssertEqual(plan.growth?.created,[p.column:3955])
        _ = try await current.recover(plan,id: UUID())
        let history = await current.history()
        XCTAssertEqual(history.entries.count,1)
        _ = try await current.save()
        XCTAssertEqual(try AnvilReader(world: root).read(p.column)?.sections[p.section]?.state(15,6,1),glass)
        let (reopened,_) = try await document(root,currentDraft.file.deletingPathExtension().lastPathComponent)
        _ = try await reopened.undo(id: UUID()); _ = try await reopened.save()
        XCTAssertNil(try AnvilReader(world: root).read(p.column))
        _ = try await reopened.redo(id: UUID()); _ = try await reopened.save()
        XCTAssertEqual(try AnvilReader(world: root).read(p.column)?.sections[p.section]?.state(15,6,1),glass)
    }

    func testEmptyChunkCreationCanRecoverWithoutBlockEdits() async throws {
        let root = try world()
        defer { try? FileManager.default.removeItem(at: root) }
        let (first,draft) = try await document(root,"first-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: draft.file) }
        let p = BlockPosition(x: 32,y: 64,z: 32)
        _ = try await first.createColumns(BlockSelection(p,p),id: UUID())
        let (current,currentDraft) = try await document(root,"current-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: currentDraft.file) }
        let plan = try await current.recoveryPlan(from: XCTUnwrap(draft.read()?.archive))
        XCTAssertTrue(plan.edits.isEmpty)
        _ = try await current.recover(plan,id: UUID())
        let created = try await current.column(p.column)
        XCTAssertNotNil(created)
        _ = try await current.undo(id: UUID())
        let undone = try await current.column(p.column)
        XCTAssertNil(undone)
    }

    func testNewChunkAppearingOnDiskAfterPreviewRejectsTheCompleteRecovery() async throws {
        let root = try world()
        defer { try? FileManager.default.removeItem(at: root) }
        let (first,draft) = try await document(root,"first-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: draft.file) }
        let p = BlockPosition(x: 32,y: 64,z: 32),box = BlockSelection(p,p)
        _ = try await first.createColumns(box,id: UUID())
        _ = try await first.fill(box,with: glass,id: UUID())
        let (current,currentDraft) = try await document(root,"current-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: currentDraft.file) }
        let plan = try await current.recoveryPlan(from: XCTUnwrap(draft.read()?.archive))
        _ = try await first.save()
        let before = await current.status()
        do { _ = try await current.recover(plan,id: UUID()); XCTFail("A chunk created after preview was overwritten") }
        catch { XCTAssertTrue(error.localizedDescription.contains("changed on disk"),error.localizedDescription) }
        let after = await current.status()
        XCTAssertEqual(after.revision,before.revision)
        XCTAssertFalse(after.isDirty)
        XCTAssertFalse(after.busy)
        XCTAssertEqual(try AnvilReader(world: root).read(p.column)?.sections[p.section]?.state(0,0,0),glass)
    }

    func testStructureGrowthPreservesExternalBlocksAndRecoversOutsideOldBounds() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("structure.nbt")
        let original = BlockClipboard(dataVersion: 3955,size: SIMD3(2,2,2),palette: [stone],indices: [UInt32](repeating: 0,count: 8),objects: [])
        try StructureFormat.write(original,to: file)
        let source = try StructureSource(file: file),(first,draft) = try await document(file,"first",structure: source)
        let extent = BlockSelection(BlockPosition(x: -2,y: -1,z: -2),BlockPosition(x: 2,y: 2,z: 2))
        _ = try await first.growStructure(to: extent,id: UUID())
        let p = BlockPosition(x: -1,y: 0,z: -1)
        _ = try await first.fill(BlockSelection(p,p),with: glass,id: UUID())
        let external = BlockClipboard(dataVersion: 3955,size: original.size,palette: [glass,stone],indices: [0,1,1,1,1,1,1,1],objects: [])
        try StructureFormat.write(external,to: file)
        let changed = try StructureSource(file: file),(current,currentDraft) = try await document(file,"current",structure: changed)
        let plan = try await current.recoveryPlan(from: XCTUnwrap(draft.read()?.archive))
        XCTAssertEqual(plan.growth?.extent?.after,extent)
        _ = try await current.recover(plan,id: UUID())
        let recovered = try await current.column(p.column)
        XCTAssertEqual(recovered?.sections[0]?.state(15,0,15),glass)
        _ = try await current.save()
        let saved = try StructureSource(file: file)
        XCTAssertEqual(saved.bounds,extent)
        XCTAssertEqual(saved.columns[ColumnAddress(x: 0,z: 0)]?.sections[0]?.state(0,0,0),glass)
        _ = try await current.undo(id: UUID())
        let bounds = await current.bounds
        XCTAssertEqual(bounds,changed.bounds)
        XCTAssertEqual(try XCTUnwrap(currentDraft.read()?.archive.commands.last).extent?.before,changed.bounds)
    }
}
