import Atlas
import CryptoKit
import Darwin
import Foundation
import XCTest

final class WorldAtlasSourceTests: XCTestCase {
    func testRegularLinkAndIdenticalReplacementKeepTheContentFingerprint() throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("region/r.0.0.mca")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: file)
        let source = try WorldAtlasSource.read(world: root)
        XCTAssertEqual(source.bytes, 3)
        XCTAssertEqual(source.files.map(\.lastPathComponent), [file.lastPathComponent])
        XCTAssertEqual(source.fileDigests[file.lastPathComponent], SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        let backing = root.appendingPathComponent("backing")
        try FileManager.default.moveItem(at: file, to: backing)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: backing)
        XCTAssertEqual(try WorldAtlasSource.read(world: root), source)
        XCTAssertNoThrow(try source.verify(names: [file.lastPathComponent, "c.0.0.mcc"]))
        try bytes.write(to: backing, options: .atomic)
        XCTAssertNoThrow(try source.verify(names: [file.lastPathComponent]))
        try Data([3, 2, 1]).write(to: backing, options: .atomic)
        XCTAssertThrowsError(try source.verify(names: [file.lastPathComponent])) {
            XCTAssertTrue($0.localizedDescription.contains("saved world changed"))
        }
    }

    func testTerrainDirectoriesPipesAndBrokenLinksAreErrorsForReadAndVerify() throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("region/r.0.0.mca")
        try Data([1]).write(to: file)
        let source = try WorldAtlasSource.read(world: root)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertThrowsError(try WorldAtlasSource.read(world: root)) { XCTAssertTrue($0.localizedDescription.contains("Not a regular file")) }
        XCTAssertThrowsError(try source.verify(names: [file.lastPathComponent])) { XCTAssertTrue($0.localizedDescription.contains("Not a regular file")) }
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(mkfifo(file.path, 0o600), 0)
        XCTAssertThrowsError(try WorldAtlasSource.read(world: root)) { XCTAssertTrue($0.localizedDescription.contains("Not a regular file")) }
        XCTAssertThrowsError(try source.verify(names: [file.lastPathComponent]))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("missing"))
        XCTAssertThrowsError(try WorldAtlasSource.read(world: root)) { XCTAssertTrue($0.localizedDescription.contains("target is unavailable")) }
        XCTAssertThrowsError(try source.verify(names: [file.lastPathComponent]))
    }

    func testCancellationPrecedesOpeningAndInterruptsChunkedHashing() throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try WorldAtlasSource.read(world: root.appendingPathComponent("missing"), check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
        let file = root.appendingPathComponent("region/r.0.0.mca")
        let bytes = Data(repeating: 7, count: 768 << 10)
        try bytes.write(to: file)
        var checks = 0
        XCTAssertThrowsError(
            try WorldAtlasSource.read(
                world: root,
                check: {
                    checks += 1
                    if checks == 6 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testSameBytesAndDateCannotHidePathReplacementDuringHashing() throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("region/r.0.0.mca")
        let replacement = root.appendingPathComponent("replacement")
        let bytes = Data(repeating: 7, count: 512 << 10)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for url in [file, replacement] {
            try bytes.write(to: url)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        var checks = 0
        var replaced = false
        XCTAssertThrowsError(
            try WorldAtlasSource.read(
                world: root,
                check: {
                    checks += 1
                    if checks == 5 {
                        XCTAssertEqual(rename(replacement.path, file.path), 0)
                        replaced = true
                    }
                })
        ) { XCTAssertTrue($0.localizedDescription.contains("saved world changed")) }
        XCTAssertTrue(replaced)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("region"), withIntermediateDirectories: true)
        return root
    }
}
