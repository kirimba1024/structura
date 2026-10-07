import XCTest
@testable import Structura

final class RecoveryConflictTests: XCTestCase {
    private let address = ColumnAddress(x: 0,z: 0)
    private let p = BlockPosition.zero
    private let q = BlockPosition(x: 1,y: 0,z: 0)
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt",properties: [:])

    private func column(_ states: [BlockState],objects: [BlockEntity] = [],entities: [NBT] = []) throws -> ChunkColumn {
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(states.count,1,1),palette: states,
                                   indices: states.indices.map { UInt32($0) },objects: objects,entities: entities)
        return try XCTUnwrap(ClipboardColumns.build(value.compactingPalette())[address])
    }

    private func document(_ root: URL,column: ChunkColumn,name: String) async throws -> (WorldDocument,DocumentDraft) {
        let draft = DocumentDraft(file: root.appendingPathComponent(name+".json"))
        let document = WorldDocument(world: root,draft: draft) { address in
            address == column.address ? DocumentSource(column: column,digest: Data([1])) : nil
        }
        try await document.restore()
        return (document,draft)
    }

    private func chest(_ count: Int8,at p: BlockPosition) -> BlockEntity {
        BlockEntity(position: p,data: .compound(["id":.string("minecraft:chest"),"Items":.list(type: 10,[
            .compound(["Slot":.byte(0),"id":.string("minecraft:diamond"),"Count":.byte(count)])])])).moved(to: p)
    }

    private func creature(_ health: Float) -> NBT {
        .compound(["id":.string("minecraft:pig"),"UUID":.ints([1,2,3,4]),"Pos":.list(type: 6,[.double(0.5),.double(0),.double(0.5)]),"Health":.float(health)])
    }

    func testSameResultDoesNotConflictOrDuplicateTheRecoveredAction() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (first,draft) = try await document(root,column: column([stone,stone]),name: "first")
        _ = try await first.fill(BlockSelection(p,q),with: glass,id: UUID())
        let (current,_) = try await document(root,column: column([glass,stone]),name: "current")
        let edits = try await current.recoveryEdits(from: XCTUnwrap(draft.read()?.archive))
        let change = try await current.edit(edits,label: "Recover",id: UUID())
        XCTAssertEqual(change.changedBlocks,1)
        _ = try await current.undo(id: UUID())
        let undone = try await current.column(address)
        XCTAssertEqual(undone?.sections[0]?.state(0,0,0),glass)
        XCTAssertEqual(undone?.sections[0]?.state(1,0,0),stone)
    }

    func testBlockDataOnlyRecoveryKeepsOtherInventoriesAndUndoes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let chestState = BlockState(name: "minecraft:chest",properties: [:])
        let (first,draft) = try await document(root,column: column([chestState,chestState],objects: [chest(1,at: p),chest(2,at: q)]),name: "first")
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [chestState],indices: [0],objects: [chest(10,at: p)])
        _ = try await first.edit([RegionEdit(selection: BlockSelection(p,p),state: stone,clipboard: clipboard)],label: "Inventory",id: UUID())
        let preserved = try XCTUnwrap(draft.read()?.archive)
        XCTAssertNil(preserved.commands.first?.pages.first?.after.changedCells)
        let (current,_) = try await document(root,column: column([chestState,chestState],objects: [chest(1,at: p),chest(20,at: q)]),name: "current")
        let edits = try await current.recoveryEdits(from: preserved)
        _ = try await current.edit(edits,label: "Recover",id: UUID())
        let recovered = try await current.column(address)
        XCTAssertTrue(recovered?.blockEntities.contains(chest(10,at: p)) == true)
        XCTAssertTrue(recovered?.blockEntities.contains(chest(20,at: q)) == true)
        _ = try await current.undo(id: UUID())
        let undone = try await current.column(address)
        XCTAssertTrue(undone?.blockEntities.contains(chest(1,at: p)) == true)
        XCTAssertTrue(undone?.blockEntities.contains(chest(20,at: q)) == true)
        let (conflicting,_) = try await document(root,column: column([chestState,chestState],objects: [chest(30,at: p),chest(20,at: q)]),name: "conflicting")
        do { _ = try await conflicting.recoveryEdits(from: preserved); XCTFail("Inventory conflict was ignored") }
        catch { XCTAssertTrue(error.localizedDescription.contains("Recovery conflict at block 0, 0, 0"),error.localizedDescription) }
    }

    func testCreatureRecoveryChecksOriginalDataAndPreservesBlocks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (first,draft) = try await document(root,column: column([stone,stone],entities: [creature(10)]),name: "first")
        _ = try await first.edit([RegionEdit(selection: BlockSelection(p,q),state: stone,removeEntities: true,changesBlocks: false)],label: "Remove pig",id: UUID())
        let preserved = try XCTUnwrap(draft.read()?.archive)
        XCTAssertEqual(preserved.commands.first?.entities?.first?.original?.count,1)
        let (current,_) = try await document(root,column: column([dirt,stone],entities: [creature(10)]),name: "current")
        let edits = try await current.recoveryEdits(from: preserved)
        _ = try await current.edit(edits,label: "Recover",id: UUID())
        let recovered = try await current.column(address)
        XCTAssertTrue(recovered?.entities.isEmpty == true)
        XCTAssertEqual(recovered?.sections[0]?.state(0,0,0),dirt)
        _ = try await current.undo(id: UUID())
        let undone = try await current.column(address)
        XCTAssertEqual(undone?.entities.first?.data,creature(10))
        let (conflicting,_) = try await document(root,column: column([stone,stone],entities: [creature(20)]),name: "conflicting")
        do { _ = try await conflicting.recoveryEdits(from: preserved); XCTFail("Creature conflict was ignored") }
        catch { XCTAssertTrue(error.localizedDescription.contains("Recovery conflict: creatures"),error.localizedDescription) }
    }

    func testApplyRejectsChangedPreviewButKeepsUnrelatedNewEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try column([stone,stone])
        let (first,draft) = try await document(root,column: original,name: "first")
        _ = try await first.fill(BlockSelection(p,p),with: glass,id: UUID())
        let (current,_) = try await document(root,column: original,name: "current")
        let edits = try await current.recoveryEdits(from: XCTUnwrap(draft.read()?.archive))
        _ = try await current.fill(BlockSelection(q,q),with: dirt,id: UUID())
        _ = try await current.edit(edits,label: "Recover",id: UUID())
        let recovered = try await current.column(address)
        XCTAssertEqual(recovered?.sections[0]?.state(1,0,0),dirt)
        _ = try await current.undo(id: UUID())
        _ = try await current.fill(BlockSelection(p,p),with: dirt,id: UUID())
        let status = await current.status()
        do { _ = try await current.edit(edits,label: "Recover",id: UUID()); XCTFail("Stale recovery was applied") }
        catch { XCTAssertTrue(error.localizedDescription.contains("changed after the recovery preview"),error.localizedDescription) }
        let after = await current.status()
        XCTAssertEqual(status.revision,after.revision)
        let unchanged = try await current.column(address)
        XCTAssertEqual(unchanged?.sections[0]?.state(0,0,0),dirt)
        XCTAssertEqual(unchanged?.sections[0]?.state(1,0,0),dirt)
    }

    func testOldDraftWithoutOriginalDataIsKeptAndNotReapplied() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try column([stone,stone]),(first,draft) = try await document(root,column: original,name: "first")
        _ = try await first.fill(BlockSelection(p,p),with: glass,id: UUID())
        var saved = try XCTUnwrap(draft.read()?.archive)
        let command = saved.commands[0],page = command.pages[0]
        saved.commands[0] = DocumentCommand(label: command.label,selection: command.selection,changedBlocks: command.changedBlocks,
            pages: [PageChange(address: page.address,before: page.before,after: page.after)])
        let (current,_) = try await document(root,column: original,name: "current")
        do { _ = try await current.recoveryEdits(from: saved); XCTFail("Old full-page replacement was allowed") }
        catch { XCTAssertTrue(error.localizedDescription.contains("no original blocks and block data"),error.localizedDescription) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: draft.file.path))
        let status = await current.status()
        XCTAssertFalse(status.isDirty)
    }

    func testDamagedOriginalPageIsRejectedBeforeRecovery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (first,draft) = try await document(root,column: column([stone]),name: "first")
        _ = try await first.fill(BlockSelection(p,p),with: glass,id: UUID())
        var saved = try XCTUnwrap(draft.read()?.archive)
        let malformed = ChunkColumn(address: address,dataVersion: 3955,
            sections: [0:SectionPage(y: 0,palette: [stone],indices: [UInt16](repeating: 1,count: 4096))],sourceBytes: 0,fingerprint: 0)
        var page = saved.commands[0].pages[0]; page.original = RecoveryPage(column: malformed,y: 0)
        saved.commands[0] = DocumentCommand(label: "Fill",selection: BlockSelection(p,p),changedBlocks: 1,pages: [page])
        XCTAssertThrowsError(try DraftRecovery(saved,world: root.path,bounds: nil)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Invalid original page"),error.localizedDescription)
        }
    }

    func testPreservedListSkipsInvalidHistoryCursors() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let draft = DocumentDraft(world: root,directory: root),directory = root.appendingPathComponent("Preserved")
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        for (index,cursors) in [(Int.min,nil),(0,Int.min),(1,nil)].enumerated() {
            let archive = DocumentArchive(world: root.path,cursor: cursors.0,savedCursor: cursors.1)
            let file = directory.appendingPathComponent(draft.file.deletingPathExtension().lastPathComponent+"-\(index).json")
            try JSONEncoder().encode(archive).write(to: file)
        }
        XCTAssertTrue(PreservedDrafts.list(for: draft).isEmpty)
    }
}
