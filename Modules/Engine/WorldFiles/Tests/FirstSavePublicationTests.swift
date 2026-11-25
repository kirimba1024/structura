import Concurrency
import Document
import FileIO
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class FirstSavePublicationTests: XCTestCase {
    func testDestinationOccupiedBeforeOrAfterPreparationKeepsTheFileHistoryAndRetry() async throws {
        for before in [false, true] {
            for kind in ["file", "empty", "directory", "link", "dangling"] {
                let folder = try folder()
                defer { try? FileManager.default.removeItem(at: folder) }
                let output = folder.appendingPathComponent("first.nbt")
                let target = folder.appendingPathComponent("external")
                let bytes = Data([1, 2, 3])
                let source = try StructureSource(value: value(), file: folder.appendingPathComponent("untitled.nbt"))
                let reader = PublicationStructureReader(source)
                let document = WorldDocument(
                    world: source.file, bounds: source.bounds, persistence: DocumentPersistence.structure(source),
                    sourcesChanged: { backing, _ in await reader.update(backing) }
                ) { try await reader.read($0) }
                _ = try await document.fill(BlockSelection(.zero, .zero), with: BlockCatalog.resolve("stone"), id: UUID())
                _ = try await document.fill(BlockSelection(.zero, .zero), with: BlockCatalog.resolve("gold_block"), id: UUID())
                _ = try await document.undo(id: UUID())
                let snapshot = await document.snapshot()
                let history = await document.history()
                let destination = DestinationRaceBacking(backing: .newStructure(source, output), phase: before ? .beforePreparation : .afterPreparation) { _ in
                    switch kind {
                    case "file", "empty": try (kind == "empty" ? Data() : bytes).write(to: output)
                    case "directory":
                        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
                        try bytes.write(to: output.appendingPathComponent("notes"))
                    default:
                        if kind == "link" { try bytes.write(to: target) }
                        try FileManager.default.createSymbolicLink(at: output, withDestinationURL: target)
                    }
                }
                do {
                    _ = try await document.save(destination: destination)
                    XCTFail("Replaced an occupied first Save: \(kind), before=\(before)")
                } catch {
                    XCTAssertFalse(error is SaveInstallationFailure)
                }
                switch kind {
                case "directory": XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent("notes")), bytes)
                case "dangling":
                    XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: output.path), target.path)
                    XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
                case "link":
                    XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: output.path), target.path)
                    XCTAssertEqual(try Data(contentsOf: target), bytes)
                default: XCTAssertEqual(try Data(contentsOf: output), kind == "empty" ? Data() : bytes)
                }
                let unchanged = await document.snapshot()
                let failed = await document.status()
                let failedHistory = await document.history()
                let location = await document.persistence?.url
                let files = await document.savedFiles
                XCTAssertEqual(unchanged.stateDigest, snapshot.stateDigest)
                XCTAssertEqual(unchanged.revision, snapshot.revision)
                XCTAssertEqual(failedHistory.cursor, history.cursor)
                XCTAssertEqual(failedHistory.entries.map(\.commandID), history.entries.map(\.commandID))
                XCTAssertTrue(failed.isDirty)
                XCTAssertTrue(failed.canUndo)
                XCTAssertTrue(failed.canRedo)
                XCTAssertFalse(failed.saving)
                XCTAssertEqual(location, source.file)
                XCTAssertTrue(files.isEmpty)
                XCTAssertFalse(FileManager.default.fileExists(atPath: source.file.path))
                let retry = folder.appendingPathComponent("retry.nbt")
                _ = try await document.save(destination: DocumentPersistence.newStructure(source, retry))
                let saved = await document.status()
                XCTAssertFalse(saved.isDirty)
                XCTAssertTrue(saved.canRedo)
                XCTAssertEqual(try StructureFormat.read(retry).state(.zero)?.name, "minecraft:stone")
                _ = try await document.redo(id: UUID())
                _ = try await document.save()
                XCTAssertEqual(try StructureFormat.read(retry).state(.zero)?.name, "minecraft:gold_block")
                XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".structura-write-") })
            }
        }
    }

    func testNewDestinationFromStoredSourcesCannotAdoptAnotherFileAndCanRetry() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ["nbt", "snbt", "schem", "litematic", "mcstructure"] {
            let original = folder.appendingPathComponent("original." + format)
            let output = folder.appendingPathComponent("copy." + format)
            try StructureFormat.write(value(), to: original)
            let originalBytes = try Data(contentsOf: original)
            let source = try StructureSource(file: original)
            let destination = DocumentPersistence.newStructure(source, output)
            let bytes = Data([7, 8, 9])
            try bytes.write(to: output)
            let prepared = try destination.prepare(view: DocumentView(), sources: [:])
            defer { prepared.release() }
            XCTAssertThrowsError(try prepared.install(sources: [:], absentVersions: [:]))
            XCTAssertEqual(try Data(contentsOf: output), bytes)
            XCTAssertEqual(try Data(contentsOf: original), originalBytes)
            prepared.release()
            try FileManager.default.removeItem(at: output)
            let retry = try destination.prepare(view: DocumentView(), sources: [:])
            defer { retry.release() }
            let installed = try retry.install(sources: [:], absentVersions: [:])
            XCTAssertEqual(installed.backing.url, output)
            XCTAssertEqual(try StructureFormat.read(output).size, value().size)
            XCTAssertEqual(try Data(contentsOf: original), originalBytes)
        }
    }

    func testUnsavedMemoryBackingDoesNotAdoptAnOccupiedSourcePath() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("untitled.nbt")
        let source = try StructureSource(value: value(), file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        _ = try await document.fill(BlockSelection(.zero, .zero), with: BlockCatalog.resolve("stone"), id: UUID())
        let bytes = Data([4, 5, 6])
        try bytes.write(to: file)
        do {
            _ = try await document.save()
            XCTFail("Adopted a file created at a virtual source path")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertFalse(status.saving)
    }

    func testIdenticalLateFileDoesNotBecomeAnAcceptedPartialSave() async throws {
        for phase in [SaveRacePhase.beforeInstall, .beforePublish] {
            let folder = try folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let output = folder.appendingPathComponent("first.nbt")
            let source = try StructureSource(value: value(), file: folder.appendingPathComponent("untitled.nbt"))
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: source.file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            _ = try await document.fill(BlockSelection(.zero, .zero), with: BlockCatalog.resolve("stone"), id: UUID())
            let before = await document.snapshot()
            let destination = DestinationRaceBacking(backing: .newStructure(source, output), phase: phase) { data in
                guard let data else { throw WorldError.invalid("Missing prepared structure") }
                try data.write(to: output)
            }
            do {
                _ = try await document.save(destination: destination)
                XCTFail("Accepted a colliding identical file")
            } catch { XCTAssertFalse(error is SaveInstallationFailure, error.localizedDescription) }
            let after = await document.snapshot()
            let status = await document.status()
            let location = await document.persistence?.url
            let files = await document.savedFiles
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            XCTAssertEqual(after.revision, before.revision)
            XCTAssertTrue(status.isDirty)
            XCTAssertTrue(status.canUndo)
            XCTAssertFalse(status.saving)
            XCTAssertEqual(location, source.file)
            XCTAssertTrue(files.isEmpty)
            XCTAssertEqual(try StructureFormat.read(output).state(.zero)?.name, "minecraft:stone")
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".structura-write-") })
        }
    }

    private func value() -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [0, 0], objects: [])
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

private struct DestinationRaceBacking: DocumentBacking {
    let backing: DocumentPersistence
    let phase: SaveRacePhase
    let occupy: @Sendable (Data?) throws -> Void

    var url: URL { backing.url }
    var isWorld: Bool { false }
    var structureVersion: Int? { backing.structureVersion }

    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }

    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        if phase == .beforePreparation { try occupy(nil) }
        let prepared = try backing.prepare(view: view, sources: sources, progress: progress)
        if phase == .afterPreparation {
            do { try occupy(nil) } catch {
                prepared.release()
                throw error
            }
        }
        if phase == .beforeInstall || phase == .beforePublish {
            guard let write = prepared as? DocumentWrite else { throw WorldError.invalid("Missing prepared writes") }
            return DocumentWrite(
                backing: write.backing, writes: write.writes, lease: write.lease, plan: write.plan, savedBacking: write.savedBacking,
                installFile: { write in
                    if phase == .beforePublish {
                        try write.check()
                        try occupy(write.data)
                        guard let data = write.data else { throw WorldError.invalid("Missing prepared structure") }
                        try DurableFile.write(data, to: write.file, publication: .create)
                    } else {
                        try occupy(write.data)
                        try write.install()
                    }
                })
        }
        return prepared
    }
}

private enum SaveRacePhase: Sendable, Equatable {
    case beforePreparation, afterPreparation, beforeInstall, beforePublish
}

private actor PublicationStructureReader {
    private var source: StructureSource

    init(_ source: StructureSource) { self.source = source }

    func read(_ address: ColumnAddress) throws -> DocumentSource? {
        source.columns[address] == nil ? nil : try DocumentPersistence.structure(source).source(address)
    }

    func update(_ backing: any DocumentBacking) {
        if case .structure(let source)? = backing as? DocumentPersistence { self.source = source }
    }
}
