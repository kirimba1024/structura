import FileIO
import Foundation
import XCTest

final class DirectoryStageTests: XCTestCase {
    func testExchangePreservesUnchangedFilesLinksAndTheOriginalUntilPublication() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("entities")
        let nested = source.appendingPathComponent("foreign")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let changed = source.appendingPathComponent("r.0.0.mca")
        let neighbor = nested.appendingPathComponent("keep.bin")
        let old = Data("original region".utf8)
        let new = Data("complete changed region".utf8)
        let kept = Data([0, 255, 7])
        try old.write(to: changed)
        try kept.write(to: neighbor)
        let link = source.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "foreign/keep.bin")
        let inode = try FileManager.default.attributesOfItem(atPath: neighbor.path)[.systemFileNumber] as? NSNumber
        let stage = try DirectoryStage(source)
        defer { try? stage.discard() }
        try DurableFile.write(new, to: stage.directory.appendingPathComponent(changed.lastPathComponent))
        XCTAssertEqual(try Data(contentsOf: changed), old)
        try stage.exchange()
        XCTAssertEqual(try Data(contentsOf: changed), new)
        XCTAssertEqual(try Data(contentsOf: neighbor), kept)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: neighbor.path)[.systemFileNumber] as? NSNumber, inode)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "foreign/keep.bin")
        XCTAssertEqual(try Data(contentsOf: stage.directory.appendingPathComponent(changed.lastPathComponent)), old)
        try stage.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.directory.path))
    }

    func testExternalReplacementRejectsExchangeAndKeepsTheExternalFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("entities")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let file = source.appendingPathComponent("r.0.0.mca")
        try Data("original".utf8).write(to: file)
        let stage = try DirectoryStage(source)
        defer { try? stage.discard() }
        let external = Data("external replacement".utf8)
        try DurableFile.write(external, to: file)
        XCTAssertThrowsError(try stage.exchange()) { XCTAssertTrue($0 is DirectoryStage.Conflict) }
        XCTAssertEqual(try Data(contentsOf: file), external)
    }

    func testValidationCanRefuseThePreparedDirectoryBeforeExchange() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("entities")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let file = source.appendingPathComponent("r.0.0.mca")
        let original = Data("original".utf8)
        let external = Data("external".utf8)
        let replacement = Data("prepared".utf8)
        try original.write(to: file)
        let stage = try DirectoryStage(source) {
            try external.write(to: file, options: .atomic)
            throw DirectoryStageValidationFailure()
        }
        defer { try? stage.discard() }
        let prepared = stage.directory.appendingPathComponent(file.lastPathComponent)
        try DurableFile.write(replacement, to: prepared)
        XCTAssertThrowsError(try stage.exchange()) { XCTAssertTrue($0 is DirectoryStageValidationFailure) }
        XCTAssertEqual(try Data(contentsOf: file), external)
        XCTAssertEqual(try Data(contentsOf: prepared), replacement)
    }
}

private struct DirectoryStageValidationFailure: Error {}
