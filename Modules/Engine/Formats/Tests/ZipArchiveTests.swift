import Formats
import Foundation
import TestSupport
import XCTest

final class ZipArchiveTests: XCTestCase {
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
