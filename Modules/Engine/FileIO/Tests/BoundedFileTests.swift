import Foundation
import WorldModel
import XCTest

@testable import FileIO

final class BoundedFileTests: XCTestCase {
    private func temporaryFile(_ bytes: Data) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try bytes.write(to: file)
        return file
    }

    func testExactLimitAndEmptyInputAreReadableButOversizeIsRejected() throws {
        let file = try temporaryFile(Data([1, 2]))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try BoundedFile.read(file, limit: 2, reason: "Too large"), Data([1, 2]))
        XCTAssertThrowsError(try BoundedFile.read(file, limit: 1, reason: "Too large"))
        try Data().write(to: file)
        XCTAssertEqual(try BoundedFile.read(file, limit: 0, reason: "Too large"), Data())
    }

    func testGrowthAfterSizeCheckCannotBypassReadLimit() throws {
        let file = try temporaryFile(Data([1, 2]))
        defer { try? FileManager.default.removeItem(at: file) }
        var grew = false
        XCTAssertThrowsError(
            try BoundedFile.read(
                file, limit: 2, reason: "Too large",
                check: {
                    guard !grew else { return }
                    grew = true
                    let writer = try FileHandle(forWritingTo: file)
                    try writer.seekToEnd()
                    try writer.write(contentsOf: Data([3]))
                    try writer.close()
                }))
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
    }

    func testCancellationIsPropagatedAndSourceIsUnchanged() throws {
        let file = try temporaryFile(Data([1, 2]))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try BoundedFile.read(file, limit: 2, reason: "Too large", check: { throw CancellationError() })) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2]))
    }
}
