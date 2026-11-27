import Darwin
import Formats
import Foundation
import TestSupport
import XCTest

final class ZipArchiveTests: XCTestCase {
    func testInstalledClientMappingKeepsArchiveContentAndReadCost() throws {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("The local Java 1.21.1 client is unavailable") }
        let name = "assets/minecraft/blockstates/oak_log.json"
        let expected = try XCTUnwrap(ZipArchive(data: Data(contentsOf: file, options: .mappedIfSafe)).read(name))
        var previous: [Double] = []
        var checked: [Double] = []
        for iteration in 0..<6 {
            for mapped in iteration.isMultiple(of: 2) ? [false, true] : [true, false] {
                let seconds = try autoreleasepool {
                    let start = Date.timeIntervalSinceReferenceDate
                    let archive = try mapped ? ZipArchive(url: file) : ZipArchive(data: Data(contentsOf: file, options: .mappedIfSafe))
                    XCTAssertEqual(try archive.read(name), expected)
                    return Date.timeIntervalSinceReferenceDate - start
                }
                if mapped { checked.append(seconds) } else { previous.append(seconds) }
            }
        }
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)
        let result: [String: Any] = [
            "bytes": size,
            "previous_seconds": previous, "checked_seconds": checked,
        ]
        print("STRUCTURA_ZIP_MAPPING " + String(decoding: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), as: UTF8.self))
    }

    func testMappedArchiveFollowsRegularLinksAndRetainsBytesAfterPathReplacement() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("client.jar")
        let link = root.appendingPathComponent("resource.zip")
        let expected = Data("resource bytes".utf8)
        try TestResources.archive([("assets/example.txt", expected)]).data.write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let archive = try ZipArchive(url: link)
        try TestResources.archive([]).data.write(to: file, options: .atomic)
        XCTAssertTrue(try ZipArchive(url: file).entries.isEmpty)
        XCTAssertEqual(try archive.read("assets/example.txt"), expected)
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try ZipArchive(url: link)) {
            XCTAssertTrue($0.localizedDescription.contains("target is unavailable"))
        }
        XCTAssertThrowsError(try ZipArchive(url: file)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoSuchFile) }
    }

    func testArchiveRejectsDirectoryPipeAndOversizedSparseInputBeforePayload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try ZipArchive(url: root)) { XCTAssertTrue($0.localizedDescription.contains("Not a regular file")) }
        let pipe = root.appendingPathComponent("pipe.zip")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        XCTAssertThrowsError(try ZipArchive(url: pipe)) { XCTAssertTrue($0.localizedDescription.contains("Not a regular file")) }
        let sparse = root.appendingPathComponent("large.zip")
        try Data().write(to: sparse)
        let writer = try FileHandle(forWritingTo: sparse)
        try writer.truncate(atOffset: 1 << 30)
        try writer.close()
        XCTAssertThrowsError(try ZipArchive(url: sparse)) { XCTAssertEqual($0.localizedDescription, "Invalid resource archive size") }
    }

    func testArchiveAndEntryOffsetsAreRelativeToSlicedData() throws {
        let expected = Data("resource bytes".utf8)
        let original = try TestResources.archive([("assets/example.txt", expected)])
        let prefixed = Data(repeating: 0xff, count: 32) + original.data
        let slice = prefixed.dropFirst(32)
        XCTAssertEqual(slice.startIndex, 32)
        let archive = try ZipArchive(data: slice)
        XCTAssertEqual(try archive.read("assets/example.txt"), expected)
        XCTAssertNil(try archive.read("missing.txt"))
    }

    func testSlicedEmptyAndTruncatedArchives() throws {
        let empty = try TestResources.archive([])
        let prefixed = Data(repeating: 0xff, count: 32) + empty.data
        let slice = prefixed.dropFirst(32)
        XCTAssertTrue(try ZipArchive(data: slice).entries.isEmpty)
        XCTAssertThrowsError(try ZipArchive(data: slice.dropLast()))
    }
}
