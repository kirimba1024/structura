import FileIO
import Foundation
import XCTest

final class ExportFileTests: XCTestCase {
    func testUTF8AndBinaryWritesShareAnExactByteBudget() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try ExportFile(file, limit: 7, format: "USDZ")
        try writer.write("é")
        try writer.write(Data([1, 2, 3, 4, 5]))
        XCTAssertThrowsError(try writer.write(Data([6]))) { error in
            XCTAssertEqual((error as? ExportTooLarge)?.format, "USDZ")
            XCTAssertEqual((error as? ExportTooLarge)?.limit, 7)
        }
        XCTAssertEqual(writer.written, 7)
        try writer.close()
        XCTAssertEqual(try Data(contentsOf: file), Data("é".utf8) + Data([1, 2, 3, 4, 5]))
    }

    func testOversizedAppendCannotChangeFlushedBytesOrConsumeTheRemainingBudget() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let prefix = Data(repeating: 8, count: 1 << 20)
        let writer = try ExportFile(file, limit: prefix.count + 3, format: "USDZ")
        try writer.write(prefix)
        XCTAssertThrowsError(try writer.write(Data([1, 2, 3, 4])))
        XCTAssertEqual(writer.written, prefix.count)
        XCTAssertEqual(try Data(contentsOf: file), prefix)
        try writer.write(Data([1, 2, 3]))
        try writer.close()
        XCTAssertEqual(try Data(contentsOf: file), prefix + Data([1, 2, 3]))
    }

    func testInvalidBudgetPreservesTheExistingFileAndZeroBudgetAllowsOnlyEmptyWrites() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([9]).write(to: file)
        XCTAssertThrowsError(try ExportFile(file, limit: -1))
        XCTAssertEqual(try Data(contentsOf: file), Data([9]))
        let writer = try ExportFile(file, limit: 0)
        try writer.write(Data())
        XCTAssertThrowsError(try writer.write("a"))
        try writer.close()
        XCTAssertEqual(try Data(contentsOf: file), Data())
    }
}
