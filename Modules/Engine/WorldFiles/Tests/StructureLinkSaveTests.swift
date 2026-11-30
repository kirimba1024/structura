import Concurrency
import Document
import FileIO
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class StructureLinkSaveTests: XCTestCase {
    func testNativeSaveUndoRedoKeepsTheLinkAndWritesTheOpenedTarget() async throws {
        for format in StructureFormat.extensions {
            let files = try linked(format: format)
            defer { try? FileManager.default.removeItem(at: files.folder) }
            let source = try StructureSource(file: files.link)
            let document = document(source)
            let before = try Data(contentsOf: files.target)
            let original = source.root["Foreign"]
            XCTAssertEqual(source.storageFile, files.target.resolvingSymlinksInPath().standardizedFileURL)
            _ = try await document.fill(source.bounds, with: BlockCatalog.resolve("glass"), id: UUID())
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try StructureSource(file: files.link)
                XCTAssertEqual(saved.clipboard.state(.zero)?.name, step == 1 ? "minecraft:stone" : "minecraft:glass", format)
                XCTAssertEqual(saved.root["Foreign"], original, format)
                XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: files.link.path), files.target.lastPathComponent)
                XCTAssertEqual(try Data(contentsOf: files.link), try Data(contentsOf: files.target))
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
                let current = await document.persistence
                let backing = try XCTUnwrap(current as? DocumentPersistence)
                XCTAssertEqual(backing.url, files.link)
                if case .structure(let savedSource) = backing { XCTAssertEqual(savedSource.storageFile, source.storageFile) }
            }
            XCTAssertNotEqual(try Data(contentsOf: files.target), before)
        }
    }

    func testExternalTargetChangeBeforeOrAfterPreparationKeepsTheFileAndUnsavedHistory() async throws {
        for prepareFirst in [false, true] {
            let files = try linked()
            defer { try? FileManager.default.removeItem(at: files.folder) }
            let source = try StructureSource(file: files.link)
            let backing = DocumentPersistence.structure(source)
            let document = document(source)
            _ = try await document.fill(source.bounds, with: BlockCatalog.resolve("glass"), id: UUID())
            let before = await document.snapshot()
            let history = await document.history()
            let address = source.bounds.lower.column
            let sources = [address: try XCTUnwrap(backing.source(address)).digest]
            let prepared = prepareFirst ? try backing.prepare(view: before, sources: sources) : nil
            defer { prepared?.release() }
            let external = try bytes(state: "gold_block")
            try external.write(to: files.target)
            if let prepared {
                XCTAssertThrowsError(try prepared.install(sources: sources, absentVersions: [:]))
                prepared.release()
            }
            do {
                _ = try await document.save()
                XCTFail("Accepted changed source")
            } catch { XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription) }
            XCTAssertEqual(try Data(contentsOf: files.target), external)
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: files.link.path), files.target.lastPathComponent)
            let after = await document.snapshot()
            let status = await document.status()
            let keptHistory = await document.history()
            let savedFiles = await document.savedFiles
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            XCTAssertEqual(keptHistory.entries.map(\.commandID), history.entries.map(\.commandID))
            XCTAssertEqual(keptHistory.cursor, history.cursor)
            XCTAssertTrue(status.isDirty)
            XCTAssertTrue(status.canUndo)
            XCTAssertTrue(savedFiles.isEmpty)
        }
    }

    func testExternalTargetChangeAfterStagingKeepsTheFileAndUnsavedHistory() async throws {
        let files = try linked()
        defer { try? FileManager.default.removeItem(at: files.folder) }
        let source = try StructureSource(file: files.link)
        let backing = DocumentPersistence.structure(source)
        let original = try Data(contentsOf: files.target)
        let external = try bytes(state: "gold_block")
        let raced = SaveInstallOverride(backing: backing) { write in
            try write.install { target in
                XCTAssertEqual(target, files.target.resolvingSymlinksInPath().standardizedFileURL)
                let staged = try FileManager.default.contentsOfDirectory(at: files.folder, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent.hasPrefix(".structura-write-") }
                XCTAssertEqual(staged.count, 1)
                XCTAssertEqual(try Data(contentsOf: XCTUnwrap(staged.first)), write.data)
                XCTAssertEqual(try Data(contentsOf: target), original)
                try external.write(to: target, options: .atomic)
                return try DurableFile.digest(target)
            }
        }
        let document = WorldDocument(world: source.file, bounds: source.bounds, persistence: raced) { try backing.source($0) }
        _ = try await document.fill(source.bounds, with: BlockCatalog.resolve("glass"), id: UUID())
        let before = await document.snapshot()
        let history = await document.history()
        do {
            _ = try await document.save()
            XCTFail("Replaced the external structure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("changed outside Structura"), error.localizedDescription)
            XCTAssertFalse(error is SaveInstallationFailure)
        }
        XCTAssertEqual(try Data(contentsOf: files.target), external)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: files.link.path), files.target.lastPathComponent)
        let status = await document.status()
        let keptHistory = await document.history()
        let after = await document.snapshot()
        let saved = await document.savedFiles
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertFalse(status.saving)
        XCTAssertEqual(keptHistory.entries.map(\.commandID), history.entries.map(\.commandID))
        XCTAssertEqual(keptHistory.cursor, history.cursor)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertTrue(saved.isEmpty)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: files.folder.path).contains { $0.hasPrefix(".structura-write-") })
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(source.bounds.lower.column)
        let undone = await document.status()
        XCTAssertEqual(restored?.sections[0]?.state(0, 0, 0).name, "minecraft:stone")
        XCTAssertTrue(undone.canRedo)
        XCTAssertEqual(try Data(contentsOf: files.target), external)
    }

    func testRetargetedMissingOrDanglingLinkCannotRedirectSaveOrUndo() async throws {
        for mode in ["retargeted", "removed", "dangling"] {
            let files = try linked()
            defer { try? FileManager.default.removeItem(at: files.folder) }
            let source = try StructureSource(file: files.link)
            let document = document(source)
            let other = files.folder.appendingPathComponent("other.nbt")
            let external = try bytes(state: "gold_block")
            if mode == "retargeted" { try external.write(to: other) }
            try FileManager.default.removeItem(at: files.link)
            if mode != "removed" { try FileManager.default.createSymbolicLink(at: files.link, withDestinationURL: other) }
            _ = try await document.fill(source.bounds, with: BlockCatalog.resolve("glass"), id: UUID())
            for step in 0..<2 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                _ = try await document.save()
                let saved = try StructureFormat.read(StructureFormat.decode(Data(contentsOf: files.target), format: .nbt))
                XCTAssertEqual(saved.state(.zero)?.name, step == 0 ? "minecraft:glass" : "minecraft:stone", mode)
                if mode == "retargeted" {
                    XCTAssertEqual(try Data(contentsOf: other), external)
                } else {
                    XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
                }
                if mode == "removed" {
                    XCTAssertFalse(FileManager.default.fileExists(atPath: files.link.path))
                } else {
                    XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: files.link.path), other.path)
                }
            }
        }
    }

    func testParentDirectoryLinkAndSaveLeaseUseTheCapturedTarget() async throws {
        let files = try linked()
        defer { try? FileManager.default.removeItem(at: files.folder) }
        let old = files.folder.appendingPathComponent("original")
        let new = files.folder.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: false)
        let target = old.appendingPathComponent("structure.nbt")
        let other = new.appendingPathComponent("structure.nbt")
        try bytes(state: "stone").write(to: target)
        let external = try bytes(state: "gold_block")
        try external.write(to: other)
        let link = files.folder.appendingPathComponent("directory")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: old)
        let source = try StructureSource(file: link.appendingPathComponent("structure.nbt"))
        let backing = DocumentPersistence.structure(source)
        let document = document(source)
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: new)
        _ = try await document.fill(source.bounds, with: BlockCatalog.resolve("glass"), id: UUID())
        let prepared = try backing.prepare(view: await document.snapshot(), sources: [:])
        defer { prepared.release() }
        XCTAssertThrowsError(try SaveLease(document: target, isWorld: false)) { XCTAssertTrue($0.localizedDescription.contains("Another window")) }
        let unrelated = try SaveLease(document: other, isWorld: false)
        unrelated.release()
        prepared.release()
        _ = try await document.save()
        XCTAssertEqual(try StructureFormat.read(target).state(.zero)?.name, "minecraft:glass")
        XCTAssertEqual(try Data(contentsOf: other), external)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), new.path)
    }

    func testExportCannotOverwriteTheCapturedSourceThroughAnotherLink() throws {
        let files = try linked()
        defer { try? FileManager.default.removeItem(at: files.folder) }
        let source = try StructureSource(file: files.link)
        let bytes = try Data(contentsOf: files.target)
        try FileManager.default.removeItem(at: files.link)
        let other = files.folder.appendingPathComponent("another.nbt")
        try FileManager.default.createSymbolicLink(at: other, withDestinationURL: files.target)
        for output in [files.link, files.target, other] {
            XCTAssertThrowsError(try source.export(source.clipboard, to: output)) { XCTAssertTrue($0.localizedDescription.contains("Choose a new file")) }
        }
        let output = files.folder.appendingPathComponent("export.nbt")
        try source.export(source.clipboard, to: output)
        XCTAssertEqual(try StructureFormat.read(output).state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(try Data(contentsOf: files.target), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.link.path))
    }

    private func document(_ source: StructureSource) -> WorldDocument {
        let backing = DocumentPersistence.structure(source)
        return WorldDocument(world: source.file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
    }

    private func bytes(state: String) throws -> Data {
        try StructureFormat.encodedRoot(StructureFormat.root(value(state), spongeVersion: nil), format: .nbt)
    }

    private func value(_ state: String = "stone") throws -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve(state)], indices: [0], objects: [])
    }

    private func linked(format: String = "nbt") throws -> (folder: URL, link: URL, target: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("structura-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let link = folder.appendingPathComponent("structure." + format)
            let target = folder.appendingPathComponent("payload.bin")
            try StructureFormat.write(value(), to: link)
            var root = try StructureFormat.decode(Data(contentsOf: link), format: StructureFileFormat(fileExtension: format)!)
            guard case .compound(var fields) = root else { throw WorldError.invalid("Missing fixture root") }
            fields["Foreign"] = .compound(["long": .long(9_007_199_254_740_993), "empty": .list(type: 4, []), "label": .string("kept")])
            root = .compound(fields)
            try StructureFormat.writeRoot(root, to: link)
            try FileManager.default.moveItem(at: link, to: target)
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: target.lastPathComponent)
            return (folder, link, target)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}

struct SaveInstallOverride: DocumentBacking {
    let backing: DocumentPersistence
    let installFile: @Sendable (FileWrite) throws -> Void
    var url: URL { backing.url }
    var isWorld: Bool { backing.isWorld }
    var structureVersion: Int? { backing.structureVersion }

    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }

    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        let prepared = try XCTUnwrap(backing.prepare(view: view, sources: sources, progress: progress) as? DocumentWrite)
        return DocumentWrite(
            backing: backing, writes: prepared.writes, lease: prepared.lease, plan: prepared.plan, savedBacking: prepared.savedBacking,
            installFile: installFile)
    }
}
