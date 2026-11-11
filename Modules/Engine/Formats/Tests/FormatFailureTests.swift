import Foundation
import WorldModel
import XCTest

@testable import Formats

final class FormatFailureTests: XCTestCase {
    func testReaderPathsPreserveTypedRootTruncationAndTrailingFailures() throws {
        let readers: [(String, (inout NBTReader) throws -> Void)] = [
            ("NBT", { _ = try $0.read() }),
            ("Structure", { _ = try $0.readStructure() }),
            ("List records", { _ = try $0.readListRanges(at: ["Items"], check: {}) }),
        ]
        let emptyRoot = try NBTWriter.encode(.compound([:]))
        for (name, read) in readers {
            for littleEndian in [false, true] {
                var invalid = NBTReader(Data([0]), littleEndian: littleEndian)
                XCTAssertThrowsError(try read(&invalid)) {
                    guard case WorldError.invalidNBTRoot = $0 else { return XCTFail("\(name): \($0)") }
                    XCTAssertEqual($0.localizedDescription, "NBT root must be a compound")
                }
                var truncated = NBTReader(Data([10]), littleEndian: littleEndian)
                XCTAssertThrowsError(try read(&truncated)) {
                    guard case WorldError.truncatedBinaryData(let offset) = $0 else { return XCTFail("\(name): \($0)") }
                    XCTAssertEqual(offset, 1)
                    XCTAssertEqual($0.localizedDescription, "Truncated binary data at byte 1")
                }
                var trailing = NBTReader(emptyRoot + Data([0]), littleEndian: littleEndian)
                XCTAssertThrowsError(try read(&trailing)) {
                    guard case WorldError.trailingNBTBytes = $0 else { return XCTFail("\(name): \($0)") }
                    XCTAssertEqual($0.localizedDescription, "Trailing NBT bytes")
                }
            }
        }
    }

    func testUnsupportedStructurePreservesItsReason() {
        XCTAssertThrowsError(try StructureFormat.read(.compound(["DataVersion": .int(3955)]))) {
            guard case WorldError.unsupportedStructureFormat = $0 else { return XCTFail("Unexpected error: \($0)") }
            XCTAssertEqual($0.localizedDescription, "Unsupported structure format")
        }
    }

    func testWriterUsesTheSameTypedRootFailure() {
        XCTAssertThrowsError(try NBTWriter.encode(.int(1))) {
            guard case WorldError.invalidNBTRoot = $0 else { return XCTFail("Unexpected error: \($0)") }
            XCTAssertEqual($0.localizedDescription, "NBT root must be a compound")
        }
    }
}
