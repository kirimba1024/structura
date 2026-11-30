import Concurrency
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class SaveRetryTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])
    private let first = BlockPosition(x: 1, y: 1, z: 1)
    private let second = BlockPosition(x: 513, y: 1, z: 1)

    private func fixture(failingAfterReplacement: Bool = false) async throws -> (URL, WorldDocument) {
        let world = try makeTestWorld()
        let reader = AnvilReader(world: world)
        let source = try XCTUnwrap(reader.source(first.column))
        var nbt = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var root) = try nbt.read() else { throw WorldError.invalid("Invalid fixture") }
        root["xPos"] = .int(32)
        try AnvilWriter.write([second.column: NBTWriter.encode(.compound(root))], to: world.appendingPathComponent("region"))
        let entities: NBT = .compound(["DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [])])
        try AnvilWriter.write([first.column: NBTWriter.encode(entities)], to: world.appendingPathComponent("entities"))
        let store = WorldStore(world: world)
        let backing = FailingSaveBacking(backing: .world(world), afterReplacement: failingAfterReplacement)
        let document = WorldDocument(world: world, persistence: backing, sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        _ = try await document.fill(BlockSelection(first, first), with: glass, id: UUID())
        _ = try await document.fill(BlockSelection(second, second), with: glass, id: UUID())
        return (world, document)
    }

    private func failSave(_ document: WorldDocument) async throws {
        do {
            _ = try await document.save()
            XCTFail("Expected a partial save failure")
        } catch { XCTAssertTrue(error is SaveInstallationFailure, error.localizedDescription) }
    }

    func testFailedStructureSaveAdoptsTheInstalledSourceBeforeRetry() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("structure.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: FailingStructureSaveBacking(backing: backing)) { try backing.source($0) }
        let editing = EditingSession(document: document, structure: source) { _ in }
        var adopted: [Data] = []
        editing.savedStructure = { adopted.append($0.digest) }
        _ = try await document.fill(BlockSelection(.zero, .zero), with: glass, id: UUID())
        do {
            try await editing.saveAccepted(refreshView: false)
            XCTFail("Expected late structure save failure")
        } catch { XCTAssertTrue(error is SaveInstallationFailure, error.localizedDescription) }
        let installed = try StructureSource(file: file)
        XCTAssertNotEqual(installed.digest, source.digest)
        XCTAssertEqual(editing.structure?.digest, installed.digest)
        XCTAssertEqual(adopted, [installed.digest])
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(editing.statusModel.savedFiles, [SavedFileChange(file: file)])
        try await editing.saveAccepted(refreshView: false)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try StructureFormat.read(file).state(.zero), glass)
        await editing.finish()
    }

    func testPartialSaveKeepsEditsAndUndoAndCanBeRetried() async throws {
        let (world, document) = try await fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let editing = EditingSession(document: document) { _ in }
        do {
            try await editing.saveAccepted()
            XCTFail("Expected a partial save failure")
        } catch { XCTAssertTrue(error is SaveInstallationFailure, error.localizedDescription) }
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(editing.statusModel.savedFiles, [SavedFileChange(file: world.appendingPathComponent("region/r.0.0.mca"))])
        let reader = AnvilReader(world: world)
        XCTAssertEqual(try reader.read(first.column)?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(try reader.read(second.column)?.sections[0]?.state(1, 1, 1), stone)
        await editing.finish()
        let status = await document.status()
        let history = await document.history()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertEqual(history.cursor, 2)
        let current = try await document.column(second.column)
        XCTAssertEqual(current?.sections[0]?.state(1, 1, 1), glass)
        _ = try await document.save()
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        XCTAssertTrue(saved.canUndo)
        XCTAssertEqual(try reader.read(second.column)?.sections[0]?.state(1, 1, 1), glass)
        _ = try await document.undo(id: UUID())
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try reader.read(first.column)?.sections[0]?.state(1, 1, 1), stone)
        XCTAssertEqual(try reader.read(second.column)?.sections[0]?.state(1, 1, 1), stone)
    }

    func testUndoAfterPartialSaveStillRequiresWritingTheRestoredState() async throws {
        let (world, document) = try await fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        try await failSave(document)
        _ = try await document.undo(id: UUID())
        _ = try await document.undo(id: UUID())
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(first.column)?.sections[0]?.state(1, 1, 1), stone)
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
    }

    func testChangedFilesKeepsAPartialSaveFailureThroughModelExportUntilRetry() async throws {
        let (world, document) = try await fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let editing = EditingSession(document: document) { _ in }
        await editing.refreshStatus()
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        let files = ChangedFilesReport(editing: editing, session: session)
        editing.save()
        await editing.waitForAcceptedWrites()
        let notice = try XCTUnwrap(editing.saveNotice)
        let receipts = editing.statusModel.savedFiles
        XCTAssertTrue(notice.contains("Injected second-file write failure"), notice)
        XCTAssertEqual(receipts.count, 1)
        XCTAssertEqual(files.messages, [notice])

        editing.select(BlockSelection(first, first))
        editing.exportMaterials = try TestResources.materials()
        let model = world.appendingPathComponent("Selection.glb")
        editing.exportModel(to: model)
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(Data(try Data(contentsOf: model).prefix(4)), Data("glTF".utf8))
        XCTAssertTrue(editing.statusModel.fileMessage.hasPrefix("Exported Selection.glb"), editing.statusModel.fileMessage)
        XCTAssertEqual(files.messages, [notice, editing.statusModel.fileMessage])
        XCTAssertEqual(editing.statusModel.savedFiles, receipts)

        editing.save()
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(files.messages, ["Saved"])
        XCTAssertEqual(editing.statusModel.savedFiles.count, 2)
        XCTAssertFalse(editing.statusModel.isDirty)
        await editing.finish()
        await session.shutdown()
    }

    func testClearAfterPartialSaveKeepsThePendingRetryAndAllCurrentChanges() async throws {
        let (world, document) = try await fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        try await failSave(document)
        let revision = await document.revision
        let history = try await document.clearHistory(revision: revision, id: UUID())
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(history.savedCursor)
        let files = await document.savedFiles
        XCTAssertEqual(files, [SavedFileChange(file: world.appendingPathComponent("region/r.0.0.mca"))])
        let before = await document.status()
        XCTAssertTrue(before.isDirty)
        XCTAssertFalse(before.canUndo)
        _ = try await document.save()
        let reader = AnvilReader(world: world)
        XCTAssertEqual(try reader.read(first.column)?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(try reader.read(second.column)?.sections[0]?.state(1, 1, 1), glass)
        let saved = await document.status()
        let savedHistory = await document.history()
        XCTAssertFalse(saved.isDirty)
        XCTAssertEqual(savedHistory.savedCursor, 0)
    }

    func testRetryStillRejectsExternalChangesAfterPartialSave() async throws {
        let (world, document) = try await fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        try await failSave(document)
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let source = try XCTUnwrap(AnvilReader(world: world).source(first.column))
        var nbt = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var root) = try nbt.read() else { return XCTFail() }
        root["mod:foreign"] = .long(7)
        try AnvilWriter.write([first.column: NBTWriter.encode(.compound(root))], to: world.appendingPathComponent("region"))
        let bytes = try Data(contentsOf: file)
        do {
            _ = try await document.save()
            XCTFail("Expected an external source conflict")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
    }

    func testFailureAfterReplacementKeepsTheReceiptWithoutClaimingSaveSuccess() async throws {
        let (world, document) = try await fixture(failingAfterReplacement: true)
        defer { try? FileManager.default.removeItem(at: world) }
        try await failSave(document)
        XCTAssertEqual(try AnvilReader(world: world).read(second.column)?.sections[0]?.state(1, 1, 1), glass)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        _ = try await document.save()
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
    }
}

private struct FailingStructureSaveBacking: DocumentBacking {
    let backing: DocumentPersistence
    var url: URL { backing.url }
    var isWorld: Bool { backing.isWorld }
    var structureVersion: Int? { backing.structureVersion }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }
    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        let prepared = try XCTUnwrap(backing.prepare(view: view, sources: sources, progress: progress) as? DocumentWrite)
        return DocumentWrite(backing: backing, writes: prepared.writes, lease: prepared.lease, savedBacking: prepared.savedBacking) { write in
            try write.install()
            throw WorldError.invalid("Injected synchronization failure after structure replacement")
        }
    }
}

private struct FailingSaveBacking: DocumentBacking {
    let backing: DocumentPersistence
    let afterReplacement: Bool
    var url: URL { backing.url }
    var isWorld: Bool { backing.isWorld }
    var structureVersion: Int? { backing.structureVersion }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }

    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        guard let prepared = try backing.prepare(view: view, sources: sources, progress: progress) as? DocumentWrite else {
            throw WorldError.invalid("Invalid prepared save")
        }
        let afterReplacement = afterReplacement
        return DocumentWrite(backing: backing, writes: prepared.writes, lease: prepared.lease, plan: prepared.plan) { write in
            let fails = write.file.deletingLastPathComponent().lastPathComponent == "region" && write.file.lastPathComponent == "r.1.0.mca"
            if fails, !afterReplacement { throw WorldError.invalid("Injected second-file write failure") }
            try write.install()
            if fails { throw WorldError.invalid("Injected synchronization failure after replacement") }
        }
    }
}
