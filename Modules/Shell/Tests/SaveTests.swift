import Concurrency
import Darwin
import Document
import FileIO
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

final class SaveTests: XCTestCase {
    private let address = ColumnAddress(x: 0, z: 0)
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])

    private func document(_ world: URL) async throws -> WorldDocument {

        let store = WorldStore(world: world)
        let value = WorldDocument(world: world, persistence: DocumentPersistence.world(world), sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        return value
    }

    func testReleasedSaveLeaseCannotUnlockANewerWriter() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let first = try SaveLease(document: world, isWorld: true)
        XCTAssertThrowsError(try SaveLease(document: world, isWorld: true))
        first.release()
        let second = try SaveLease(document: world, isWorld: true)
        first.release()
        XCTAssertThrowsError(try SaveLease(document: world, isWorld: true))
        second.release()
        let third = try SaveLease(document: world, isWorld: true)
        third.release()
    }

    func testSynchronizationFailureIsNotReportedAsDurableSuccess() throws {
        var descriptors = [Int32](repeating: 0, count: 2)
        XCTAssertEqual(pipe(&descriptors), 0)
        defer {
            close(descriptors[0])
            close(descriptors[1])
        }
        let unsupported = URL(fileURLWithPath: "/dev/fd/\(descriptors[0])")
        XCTAssertThrowsError(try DurableFile.synchronize(unsupported))
        XCTAssertThrowsError(try DurableFile.synchronize(unsupported, directory: true))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("state")
        try DurableFile.write(Data("confirmed".utf8), to: file)
        XCTAssertEqual(try Data(contentsOf: file), Data("confirmed".utf8))
        try DurableFile.synchronize(directory, directory: true)
    }

    func testFinishedSaveImmediatelyReleasesTheDocumentLock() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: glass, id: UUID())
        _ = try await document.save()
        let next = try SaveLease(document: world, isWorld: true)
        next.release()
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(1, 1, 1), glass)
    }

    func testDurableReplacementKeepsPermissionsAndLeavesNoTemporaryFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("private/state")
        try DurableFile.write(Data([1, 2, 3]), to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        let bytes = Data(repeating: 7, count: 1 << 20)
        try DurableFile.write(bytes, to: file)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o640)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), ["state"])
    }

    func testFailedDurablePublicationPreservesExistingContentsAndCleansTheTemporaryFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("state")
        let child = target.appendingPathComponent("retained")
        try DurableFile.write(Data([1, 2, 3]), to: child)
        XCTAssertThrowsError(try DurableFile.write(Data([4, 5, 6]), to: target))
        XCTAssertEqual(try Data(contentsOf: child), Data([1, 2, 3]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["state"])
    }

    func testUnchangedSaveDoesNotWriteOrRefreshTheWorld() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }

        let document = WorldDocument(
            world: world, persistence: DocumentPersistence.world(world), sourcesChanged: { _, _ in XCTFail("Unchanged save must not refresh terrain") }
        ) { _ in
            XCTFail("Unchanged save must not reread columns")
            return nil
        }
        let original = await document.snapshot()
        let files = try FileManager.default.subpathsOfDirectory(atPath: world.path)
        let change = try await document.save()
        XCTAssertEqual(change.revision, original.revision)
        XCTAssertTrue(change.affected.isEmpty)
        let changes = await document.savedFiles
        XCTAssertTrue(changes.isEmpty)
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: world.path), files)
    }

    func testSaveUndoSaveKeepsSessionHistoryAndReopenStartsFresh() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let p = BlockPosition(x: 1, y: 1, z: 1)
        let document = try await document(world)
        _ = try await document.fill(BlockSelection(p, p), with: glass, id: UUID())
        _ = try await document.save()
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        XCTAssertTrue(saved.canUndo)
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(1, 1, 1), glass)
        _ = try await document.undo(id: UUID())
        let undo = await document.status()
        XCTAssertTrue(undo.isDirty)
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(1, 1, 1), stone)
        let changes = await document.savedFiles
        XCTAssertEqual(changes, [SavedFileChange(file: world.appendingPathComponent("region/r.0.0.mca"))])
        let reopened = try await self.document(world)
        let status = await reopened.status()
        let reopenedFiles = await reopened.savedFiles
        XCTAssertTrue(reopenedFiles.isEmpty)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canRedo)
        XCTAssertFalse(status.canUndo)
        _ = try await document.redo(id: UUID())
        let restored = try await document.column(address)
        XCTAssertEqual(restored?.sections[0]?.state(1, 1, 1), glass)
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(1, 1, 1), glass)
    }

    func testDiscardDoesNotSaveOrRestoreUnsavedEdits() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        let p = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(p, p), with: glass, id: UUID())
        try await document.discardUnsavedChanges()
        let reopened = try await self.document(world)
        let status = await reopened.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertEqual(try AnvilReader(world: world).read(address)?.sections[0]?.state(1, 1, 1), stone)
        let column = try await reopened.column(address)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), stone)
    }

    func testSmallSaveReportsItsWorkAndDuration() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        let p = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(p, p), with: glass, id: UUID())
        let progress = LoadingProgress(name: "Save", step: LoadingStep(title: "Start"))
        let start = ProcessInfo.processInfo.systemUptime
        _ = try await document.save { progress.update($0) }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        progress.finish(.completed)
        XCTAssertTrue(progress.snapshot.stages.contains { $0.title == "Preparing changed columns" })
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        print("SMALL_SAVE one changed block: \(elapsed*1000) ms")
        try String(format: "%.3f ms\n", elapsed * 1000).write(to: URL(fileURLWithPath: "/tmp/structura-small-save.txt"), atomically: true, encoding: .utf8)
    }

    func testSourceConflictDoesNotOverwriteExternalEdit() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await document(world)
        let p = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(p, p), with: glass, id: UUID())
        let file = world.appendingPathComponent("region/r.0.0.mca")
        var changed = try Data(contentsOf: file)
        changed[8198] ^= 1
        try changed.write(to: file)
        do {
            _ = try await document.save()
            XCTFail("External data was overwritten")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: file), changed)
    }

    func testSaveSnapshotDoesNotMarkNewerEditsSaved() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let gate = SaveReadGate()
        let store = WorldStore(world: world)

        let document = WorldDocument(world: world, persistence: DocumentPersistence.world(world), sourcesChanged: { await store.refresh($0, affected: $1) }) {
            await gate.waitIfArmed()
            return try await store.documentSource($0)
        }
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 2, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(first, first), with: glass, id: UUID())
        await gate.arm()
        let saving = Task { try await document.save() }
        await gate.waitUntilBlocked()
        let waitingHistory = await document.history()
        let waitingRevision = await document.revision
        do {
            _ = try await document.clearHistory(revision: waitingRevision, id: UUID())
            XCTFail("Clear raced the saved history checkpoint")
        } catch { XCTAssertTrue(error.localizedDescription.contains("current save")) }
        let retainedHistory = await document.history()
        XCTAssertEqual(retainedHistory, waitingHistory)
        _ = try await document.fill(BlockSelection(second, second), with: glass, id: UUID())
        await gate.release()
        _ = try await saving.value
        let status = await document.status()
        let history = await document.history()
        XCTAssertTrue(status.isDirty)
        XCTAssertEqual(history.savedCursor, 1)
        XCTAssertEqual(history.cursor, 2)
        let disk = try AnvilReader(world: world).read(address)
        XCTAssertEqual(disk?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(disk?.sections[0]?.state(2, 1, 1), stone)
        let reopened = try await self.document(world)
        let column = try await reopened.column(address)
        XCTAssertEqual(column?.sections[0]?.state(2, 1, 1), stone)
        let fresh = await reopened.status()
        XCTAssertFalse(fresh.canUndo)
        XCTAssertFalse(fresh.canRedo)
        _ = try await document.undo(id: UUID())
        let undone = await document.status()
        XCTAssertFalse(undone.isDirty)
    }

    func testStructureSaveDropsOldEditorHistoryAndPathsButKeepsContentMetadata() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let file = world.appendingPathComponent("structure.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
        guard case .compound(var root) = try StructureFormat.root(value, spongeVersion: nil) else { return XCTFail() }
        root["Custom"] = .long(42)
        for key in ["StructuraImportedHistory", "StructuraLegacyProject", "StructuraRecoveryNotice", "StructuraSource"] {
            root[key] = .string("Old editor state")
        }
        try StructureFormat.writeRoot(.compound(root), to: file)
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source)) {
            try await store.documentSource($0)
        }
        _ = try await document.fill(source.bounds, with: glass, id: UUID())
        _ = try await document.save()
        let saved = try StructureSource(file: file)
        XCTAssertEqual(saved.clipboard.state(.zero), glass)
        XCTAssertEqual(saved.root["Custom"], .long(42))
        for key in ["StructuraImportedHistory", "StructuraLegacyProject", "StructuraRecoveryNotice", "StructuraSource"] { XCTAssertNil(saved.root[key]) }
    }

    func testStructureSaveRetainsUndoOnlyInTheOpenSession() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("model.nbt")
        let p = BlockPosition.zero
        let original = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
        try StructureFormat.write(original, to: file)
        func openDocument() async throws -> WorldDocument {
            let source = try StructureSource(file: file)
            let store = WorldStore(world: file, structure: source)
            let value = WorldDocument(
                world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source),
                sourcesChanged: { await store.refresh($0, affected: $1) }
            ) { try await store.documentSource($0) }
            return value
        }
        let document = try await openDocument()
        _ = try await document.fill(BlockSelection(p, p), with: glass, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try StructureFormat.read(file).state(p), glass)
        let reopened = try await openDocument()
        let status = await reopened.status()
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.canRedo)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try StructureFormat.read(file).state(p), stone)
    }
}

private actor SaveReadGate {
    private var armed = false
    private var blocked: CheckedContinuation<Void, Never>?
    private var observers: [CheckedContinuation<Void, Never>] = []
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
    func release() {
        blocked?.resume()
        blocked = nil
    }
}

extension SaveTests {
}
