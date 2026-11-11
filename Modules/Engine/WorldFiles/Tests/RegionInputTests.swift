import Darwin
import Foundation
import TestSupport
import WorldModel
import XCTest

@testable import WorldFiles

final class RegionInputTests: XCTestCase {
    func testMissingAndZeroLengthRegionsRemainEmptyAcrossReaders() throws {
        let world = try folder()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        XCTAssertTrue(try reader.mapCatalog().isEmpty)
        for name in ["region", "entities", "poi"] {
            XCTAssertNil(try reader.source(address, folder: name))
            let directory = world.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent("r.0.0.mca")
            try Data().write(to: file)
            XCTAssertNil(try reader.source(address, folder: name))
            XCTAssertEqual(try Data(contentsOf: file), Data())
        }
        XCTAssertTrue(try reader.mapCatalog().isEmpty)
        XCTAssertTrue(try XCTUnwrap(reader.regionFiles().first).columns().isEmpty)
        XCTAssertThrowsError(try reader.mapCatalog(check: { throw CancellationError() })) { XCTAssertTrue($0 is CancellationError) }
    }

    func testBrokenRegionLinksRefuseReadingCatalogsAndSavePreparation() throws {
        let world = try folder()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        for name in ["region", "entities", "poi"] {
            let directory = world.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent("r.0.0.mca")
            let missing = directory.appendingPathComponent("missing")
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: missing)
            XCTAssertThrowsError(try reader.source(address, folder: name)) { XCTAssertTrue($0.localizedDescription.contains("r.0.0.mca")) }
            XCTAssertThrowsError(try AnvilWriter.prepare([address: Data([10, 0, 0, 0])], to: directory))
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), missing.path)
            XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["r.0.0.mca"])
        }
        XCTAssertThrowsError(try reader.mapCatalog()) { XCTAssertTrue($0.localizedDescription.contains("r.0.0.mca")) }
        XCTAssertThrowsError(try XCTUnwrap(reader.regionFiles().first).columns())
    }

    func testUnreadableRegionDirectoryDoesNotBecomeMissingInput() throws {
        if geteuid() == 0 { throw XCTSkip("Root bypasses the fixture's directory permissions") }
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let directory = world.appendingPathComponent("region")
        let file = directory.appendingPathComponent("r.0.0.mca")
        let original = try Data(contentsOf: file)
        let reader = AnvilReader(world: world)
        let region = try XCTUnwrap(reader.regionFiles().first)
        let address = ColumnAddress(x: 0, z: 0)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        XCTAssertThrowsError(try reader.source(address)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoPermission) }
        XCTAssertThrowsError(try reader.mapCatalog()) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoPermission) }
        XCTAssertThrowsError(try region.columns()) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoPermission) }
        XCTAssertThrowsError(try AnvilWriter.prepare([address: Data([10, 0, 0, 0])], to: directory)) {
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoPermission)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testTruncatedRegionsRefuseCatalogsAndSaveWithoutChangingBytes() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world)
        let region = try XCTUnwrap(reader.regionFiles().first)
        let directory = world.appendingPathComponent("region")
        for size in [1, 4096, 8191] {
            let bytes = Data(repeating: 7, count: size)
            try bytes.write(to: region.file)
            XCTAssertThrowsError(try reader.source(.init(x: 0, z: 0)))
            XCTAssertThrowsError(try reader.mapCatalog()) {
                XCTAssertTrue($0.localizedDescription.contains("Truncated region header"))
                XCTAssertTrue($0.localizedDescription.contains("r.0.0.mca"))
            }
            XCTAssertThrowsError(try region.columns())
            XCTAssertThrowsError(try AnvilWriter.prepare([.init(x: 0, z: 0): Data([10, 0, 0, 0])], to: directory))
            XCTAssertEqual(try Data(contentsOf: region.file), bytes)
        }
    }

    func testDirectoriesAndPipesCannotBecomeEmptyRegions() throws {
        for kind in ["directory", "pipe"] {
            let world = try folder()
            defer { try? FileManager.default.removeItem(at: world) }
            let directory = world.appendingPathComponent("region")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent("r.0.0.mca")
            let writer: FileHandle?
            if kind == "directory" {
                try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
                writer = nil
            } else {
                XCTAssertEqual(mkfifo(file.path, 0o600), 0)
                let descriptor = open(file.path, O_RDWR | O_NONBLOCK)
                guard descriptor >= 0 else { return XCTFail("Unable to open fixture pipe") }
                writer = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                try writer?.write(contentsOf: Data(repeating: 0, count: 8192))
            }
            defer { try? writer?.close() }
            let reader = AnvilReader(world: world)
            XCTAssertThrowsError(try reader.source(.init(x: 0, z: 0))) { XCTAssertTrue($0.localizedDescription.contains("Not a regular file")) }
            XCTAssertThrowsError(try reader.mapCatalog()) { XCTAssertTrue($0.localizedDescription.contains("Not a regular file")) }
            XCTAssertThrowsError(try XCTUnwrap(reader.regionFiles().first).columns()) {
                XCTAssertTrue($0.localizedDescription.contains("Not a regular file"))
            }
            XCTAssertThrowsError(try AnvilWriter.prepare([.init(x: 0, z: 0): Data([10, 0, 0, 0])], to: directory)) {
                XCTAssertTrue($0.localizedDescription.contains("Not a regular file"))
            }
        }
    }

    func testWorkingRegionLinkKeepsPayloadAndCatalogVersion() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world)
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let target = world.appendingPathComponent("original-region")
        let bytes = try Data(contentsOf: file)
        let source = try XCTUnwrap(reader.source(.init(x: 0, z: 0)))
        let catalog = try reader.mapCatalog()
        try FileManager.default.moveItem(at: file, to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertEqual(try reader.source(.init(x: 0, z: 0))?.digest, source.digest)
        XCTAssertEqual(try reader.mapCatalog(), catalog)
        XCTAssertEqual(try Data(contentsOf: target), bytes)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), target.path)
    }

    func testHeaderBytesAndVersionBelongToTheOpenedFileAfterPathReplacement() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let region = try XCTUnwrap(AnvilReader(world: world).regionFiles().first)
        let original = try Data(contentsOf: region.file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1234)], ofItemAtPath: region.file.path)
        let replacement = world.appendingPathComponent("replacement")
        let bytes = Data(repeating: 0, count: 16384)
        try bytes.write(to: replacement)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 5678)], ofItemAtPath: replacement.path)
        var checks = 0
        let header = try XCTUnwrap(
            region.header {
                checks += 1
                if checks == 2 { XCTAssertEqual(rename(replacement.path, region.file.path), 0) }
            })
        XCTAssertEqual(header.data, original.prefix(8192))
        XCTAssertEqual(header.size, Int64(original.count))
        XCTAssertEqual(header.modified, 1234)
        XCTAssertEqual(try Data(contentsOf: region.file), bytes)
        XCTAssertEqual(checks, 2)
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
