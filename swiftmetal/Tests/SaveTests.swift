import XCTest
@testable import Structura

final class SaveTests: XCTestCase {
    private let address = ColumnAddress(x: 0,z: 0)
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])

    private func document(_ world: URL) async throws -> WorldDocument {
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        let store = WorldStore(world: world)
        let value = WorldDocument(world: world,draft: draft,persistence: .world(world),sourcesChanged: { await store.refresh($0) }) { try await store.documentSource($0) }
        try await value.restore(); return value
    }

    func testSaveUndoSaveReopenKeepsHistoryAndSavedState() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let p = BlockPosition(x: 1,y: 1,z: 1),document = try await document(world)
        _ = try await document.fill(BlockSelection(p,p),with: glass,id: UUID())
        _ = try await document.save()
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty); XCTAssertTrue(saved.canUndo)
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(1,1,1),glass)
        _ = try await document.undo(id: UUID())
        let undo = await document.status()
        XCTAssertTrue(undo.isDirty)
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(1,1,1),stone)
        let reopened = try await self.document(world),status = await reopened.status()
        XCTAssertFalse(status.isDirty); XCTAssertTrue(status.canRedo)
        _ = try await reopened.redo(id: UUID())
        let restored = try await reopened.column(address)
        XCTAssertEqual(restored?.sections[0]?.state(1,1,1),glass)
        let destination = world.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let state = try await reopened.exportState()
        try WorldExport.saveCopy(world: world,to: destination,view: state.view,sources: state.sources)
        XCTAssertEqual(try AnvilReader(world: destination).read(address)?.sections[0]?.state(1,1,1),glass)
    }

    func testSourceConflictDoesNotOverwriteExternalEdit() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world),p = BlockPosition(x: 1,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(p,p),with: glass,id: UUID())
        let file = world.appendingPathComponent("region/r.0.0.mca")
        var changed = try Data(contentsOf: file); changed[8198] ^= 1; try changed.write(to: file)
        do { _ = try await document.save(); XCTFail("External data was overwritten") } catch {}
        XCTAssertEqual(try Data(contentsOf: file),changed)
    }

    func testSaveSnapshotDoesNotMarkNewerEditsSaved() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let gate = SaveReadGate(),store = WorldStore(world: world)
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let document = WorldDocument(world: world,draft: draft,persistence: .world(world),sourcesChanged: { await store.refresh($0) }) {
            await gate.waitIfArmed()
            return try await store.documentSource($0)
        }
        try await document.restore()
        let first = BlockPosition(x: 1,y: 1,z: 1),second = BlockPosition(x: 2,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(first,first),with: glass,id: UUID())
        await gate.arm()
        let saving = Task { try await document.save() }
        await gate.waitUntilBlocked()
        _ = try await document.fill(BlockSelection(second,second),with: glass,id: UUID())
        await gate.release()
        _ = try await saving.value
        let status = await document.status(),history = await document.history()
        XCTAssertTrue(status.isDirty)
        XCTAssertEqual(history.savedCursor,1); XCTAssertEqual(history.cursor,2)
        let disk = try AnvilReader(world: world).read(address)
        XCTAssertEqual(disk?.sections[0]?.state(1,1,1),glass)
        XCTAssertEqual(disk?.sections[0]?.state(2,1,1),stone)
        let reopened = try await self.document(world),column = try await reopened.column(address)
        XCTAssertEqual(column?.sections[0]?.state(2,1,1),glass)
        _ = try await reopened.undo(id: UUID())
        let undone = await reopened.status()
        XCTAssertFalse(undone.isDirty)
    }

    func testRecoveryPreservesExternalChangeAndBackup() throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft")),path = "region/r.0.0.mca"
        var backup: URL?
        do {
            var transaction = try FileTransaction(document: world,isWorld: true,draft: draft,paths: [path],lease: SaveLease(document: world,isWorld: true))
            backup = transaction.old.appendingPathComponent(path)
            try Data([8]).write(to: transaction.staging.appendingPathComponent(path))
            try transaction.seal(); try transaction.install()
        }
        try Data([9]).write(to: world.appendingPathComponent(path))
        XCTAssertThrowsError(try FileTransaction.recover(document: world,isWorld: true,draft: draft))
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent(path)),Data([9]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(backup).path))
        let notice = try FileTransaction.recoverOrSetAside(document: world,isWorld: true,draft: draft)
        XCTAssertTrue(notice?.contains("interrupted save") == true)
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent(path)),Data([9]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(backup).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
        XCTAssertNil(try FileTransaction.recoverOrSetAside(document: world,isWorld: true,draft: draft))
    }

    func testPartialFileInstallRecoversAllOriginals() throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let paths = ["region/r.0.0.mca","level.dat"]
        let originals = [try Data(contentsOf: world.appendingPathComponent(paths[0])),Data([2,3,4])]
        try originals[1].write(to: world.appendingPathComponent(paths[1]))
        do {
            var transaction = try FileTransaction(document: world,isWorld: true,draft: draft,paths: paths,lease: SaveLease(document: world,isWorld: true))
            for path in paths { try Data([9,8,7]).write(to: transaction.staging.appendingPathComponent(path)) }
            try transaction.seal()
            XCTAssertThrowsError(try transaction.install { _ in throw WorldError.invalid("Power lost") })
        }
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        for (i,path) in paths.enumerated() { XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent(path)),originals[i]) }
    }

    func testCommittedCheckpointSurvivesLaterDraftEdits() throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft")),path = "region/r.0.0.mca"
        do {
            var transaction = try FileTransaction(document: world,isWorld: true,draft: draft,paths: [path],lease: SaveLease(document: world,isWorld: true))
            try Data([7,8,9]).write(to: transaction.staging.appendingPathComponent(path))
            try transaction.seal(); try transaction.install()
            var archive = DocumentArchive(world: world.path); archive.saveTransaction = transaction.directory.lastPathComponent
            let digest = try draft.write(archive,replacing: nil)
            try transaction.checkpoint(digest)
            archive.savedDigest = Data([1,2,3]); _ = try draft.write(archive,replacing: digest)
        }
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent(path)),Data([7,8,9]))
    }

    func testStructureSaveAndUndoAcrossReopen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("model.nbt"),p = BlockPosition(x: 0,y: 0,z: 0)
        let original = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [stone],indices: [0],objects: [])
        try StructureFormat.write(original,to: file)
        func openDocument() async throws -> WorldDocument {
            let source = try StructureSource(file: file),store = WorldStore(world: file,structure: source)
            let value = WorldDocument(world: file,draft: DocumentDraft(world: file,directory: folder.appendingPathComponent("draft")),bounds: source.bounds,persistence: .structure(source),sourcesChanged: { await store.refresh($0) }) { try await store.documentSource($0) }
            try await value.restore(); return value
        }
        let document = try await openDocument()
        _ = try await document.fill(BlockSelection(p,p),with: glass,id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try StructureFormat.read(file).state(p),glass)
        let reopened = try await openDocument()
        _ = try await reopened.undo(id: UUID()); _ = try await reopened.save()
        XCTAssertEqual(try StructureFormat.read(file).state(p),stone)
    }
}

private actor SaveReadGate {
    private var armed = false
    private var blocked: CheckedContinuation<Void,Never>?
    private var observers: [CheckedContinuation<Void,Never>] = []
    func arm() { armed = true }
    func waitIfArmed() async {
        guard armed else { return }
        armed = false
        await withCheckedContinuation { continuation in
            blocked = continuation
            for observer in observers { observer.resume() }
            observers.removeAll()
        }
    }
    func waitUntilBlocked() async {
        if blocked != nil { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func release() { blocked?.resume(); blocked = nil }
}

extension SaveTests {
    func testWorldChangedInMinecraftOpensAsItIsAndPreservesTheDraft() async throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let first = BlockPosition(x: 1,y: 1,z: 1),second = BlockPosition(x: 2,y: 1,z: 1)
        let document = try await document(world)
        _ = try await document.fill(BlockSelection(first,first),with: glass,id: UUID())
        _ = try await document.save()
        _ = try await document.fill(BlockSelection(second,second),with: glass,id: UUID())
        let region = world.appendingPathComponent("region/r.0.0.mca")
        try FileManager.default.removeItem(at: region)
        try FileManager.default.copyItem(at: other.appendingPathComponent("region/r.0.0.mca"),to: region)
        let reopened = try await self.document(world)
        let status = await reopened.status(),notice = await reopened.restoreNotice
        XCTAssertFalse(status.canUndo); XCTAssertFalse(status.isDirty)
        let column = try await reopened.column(address)
        XCTAssertEqual(column?.sections[0]?.state(2,1,1),BlockState(name: "minecraft:dirt",properties: [:]))
        XCTAssertTrue(notice?.contains("unsaved") == true,notice ?? "no notice")
        let preserved = try FileManager.default.contentsOfDirectory(at: world.appendingPathComponent("draft/Preserved"),includingPropertiesForKeys: nil)
        XCTAssertEqual(preserved.count,1)
        let kept = try JSONDecoder().decode(DocumentArchive.self,from: Data(contentsOf: preserved[0]))
        XCTAssertEqual(kept.commands.count,2); XCTAssertEqual(kept.cursor,2)
        _ = try await reopened.fill(BlockSelection(first,first),with: glass,id: UUID())
        _ = try await reopened.save()
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(1,1,1),glass)
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(2,1,1),BlockState(name: "minecraft:dirt",properties: [:]))
    }

    func testChangedWorldWithOnlySavedHistoryReportsArchivedHistory() async throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let p = BlockPosition(x: 1,y: 1,z: 1),document = try await document(world)
        _ = try await document.fill(BlockSelection(p,p),with: glass,id: UUID())
        _ = try await document.save()
        let region = world.appendingPathComponent("region/r.0.0.mca")
        try FileManager.default.removeItem(at: region)
        try FileManager.default.copyItem(at: other.appendingPathComponent("region/r.0.0.mca"),to: region)
        let reopened = try await self.document(world),notice = await reopened.restoreNotice
        XCTAssertTrue(notice?.contains("Undo history") == true,notice ?? "no notice")
        XCTAssertFalse(notice?.contains("unsaved") == true)
    }
}
