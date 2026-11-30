import Darwin
import Foundation
import WorldModel
import XCTest

@testable import FileIO

final class BoundedFileTests: XCTestCase {
    func testMappedInputKeepsItsOpenedBytesAfterReplacementAndCopiesOnMutation() throws {
        let original = Data(0..<32)
        let next = Data(repeating: 7, count: 32)
        let file = try temporaryFile(original)
        let replacement = try temporaryFile(next)
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: replacement)
        }
        let mapped = try BoundedFile.map(file, limit: original.count, reason: "Too large")
        XCTAssertEqual(rename(replacement.path, file.path), 0)
        XCTAssertEqual(mapped, original)
        var changed = mapped
        changed[0] = 9
        XCTAssertEqual(changed[0], 9)
        XCTAssertEqual(mapped, original)
        XCTAssertEqual(try Data(contentsOf: file), next)
        try Data().write(to: file)
        XCTAssertEqual(try BoundedFile.map(file, limit: 0, reason: "Too large"), Data())
    }

    func testMappedInputRejectsOversizeBeforeMappingAndRefusesNonregularFiles() throws {
        let file = try temporaryFile(Data())
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try FileHandle(forWritingTo: file)
        try writer.truncate(atOffset: 1 << 30)
        try writer.close()
        XCTAssertThrowsError(try BoundedFile.map(file, limit: (1 << 30) - 1, reason: "Too large")) {
            XCTAssertEqual($0.localizedDescription, "Too large")
        }
        XCTAssertThrowsError(try BoundedFile.map(FileManager.default.temporaryDirectory, limit: 2, reason: "Too large")) {
            XCTAssertTrue($0.localizedDescription.contains("Not a regular file"))
        }
        XCTAssertThrowsError(try BoundedFile.map(file, limit: -1, reason: "Too large"))
    }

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
        var checks = 0
        XCTAssertThrowsError(
            try BoundedFile.read(
                file, limit: 2, reason: "Too large",
                check: {
                    checks += 1
                    guard checks == 2 else { return }
                    let writer = try FileHandle(forWritingTo: file)
                    try writer.seekToEnd()
                    try writer.write(contentsOf: Data([3]))
                    try writer.close()
                }))
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
        XCTAssertEqual(checks, 2)
    }

    func testCancellationIsPropagatedAndSourceIsUnchanged() throws {
        let file = try temporaryFile(Data([1, 2]))
        defer { try? FileManager.default.removeItem(at: file) }
        var checks = 0
        XCTAssertThrowsError(
            try BoundedFile.read(file, limit: 2, reason: "Too large") {
                checks += 1
                if checks == 3 { throw CancellationError() }
            }
        ) { error in XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(checks, 3)
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2]))
    }

    func testCancellationPrecedesOpeningAndSizeChecks() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try BoundedFile.read(missing, limit: 2, reason: "Too large", check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testPathReplacementCannotChangeTheOpenedInput() throws {
        let file = try temporaryFile(Data([1, 2]))
        let replacement = try temporaryFile(Data([3, 4, 5]))
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: replacement)
        }
        var checks = 0
        let bytes = try BoundedFile.read(
            file, limit: 2, reason: "Too large",
            check: {
                checks += 1
                if checks == 2 { XCTAssertEqual(rename(replacement.path, file.path), 0) }
            })
        XCTAssertEqual(bytes, Data([1, 2]))
        XCTAssertEqual(try Data(contentsOf: file), Data([3, 4, 5]))
    }

    func testOversizedSparseInputIsRejectedBeforePayloadReading() throws {
        let file = try temporaryFile(Data())
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try FileHandle(forWritingTo: file)
        try writer.truncate(atOffset: (64 << 20) + 1)
        try writer.close()
        var checks = 0
        XCTAssertThrowsError(try BoundedFile.read(file, limit: 64 << 20, reason: "Too large", check: { checks += 1 })) {
            XCTAssertEqual($0.localizedDescription, "Too large")
        }
        XCTAssertEqual(checks, 1)
    }

    func testMissingInputKeepsItsCocoaErrorAndPOSIXCause() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try BoundedFile.read(file, limit: 2, reason: "Too large")) { error in
            let cocoa = error as? CocoaError
            XCTAssertEqual(cocoa?.code, .fileReadNoSuchFile)
            XCTAssertEqual(cocoa?.userInfo[NSFilePathErrorKey] as? String, file.path)
            let cause = cocoa?.userInfo[NSUnderlyingErrorKey] as? NSError
            XCTAssertEqual(cause?.domain, NSPOSIXErrorDomain)
            XCTAssertEqual(cause?.code, Int(ENOENT))
        }
    }

    func testLinksToRegularFilesAreReadableAndBrokenLinksRemainErrors() throws {
        let file = try temporaryFile(Data([1, 2]))
        let link = file.appendingPathExtension("link")
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: file)
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertEqual(try BoundedFile.read(link, limit: 2, reason: "Too large"), Data([1, 2]))
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try BoundedFile.read(link, limit: 2, reason: "Too large")) {
            XCTAssertTrue($0.localizedDescription.contains("target is unavailable"))
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), file.path)
    }

    func testNonregularInputIsRejected() throws {
        XCTAssertThrowsError(try BoundedFile.read(FileManager.default.temporaryDirectory, limit: 64 << 20, reason: "Too large")) {
            XCTAssertTrue($0.localizedDescription.contains("Not a regular file"))
        }
    }

    func testCallerCanRefuseLinksWhileKeepingRegularInputNonblockingAndCloseOnExec() throws {
        let file = try temporaryFile(Data([1, 2]))
        let link = file.appendingPathExtension("link")
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: file)
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try FileInput.open(link, followingSymlinks: false))
        let input = try FileInput.open(file, followingSymlinks: false)
        defer { try? input.handle.close() }
        XCTAssertEqual(input.size, 2)
        XCTAssertEqual(try input.handle.readToEnd(), Data([1, 2]))
        XCTAssertNotEqual(fcntl(input.handle.fileDescriptor, F_GETFL) & O_NONBLOCK, 0)
        XCTAssertNotEqual(fcntl(input.handle.fileDescriptor, F_GETFD) & FD_CLOEXEC, 0)
    }

    func testNamedPipeIsRejectedAsAFileEvenWhenItHasReadableBytes() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(mkfifo(file.path, 0o600), 0)
        defer { try? FileManager.default.removeItem(at: file) }
        let descriptor = open(file.path, O_RDWR | O_NONBLOCK)
        guard descriptor >= 0 else { return XCTFail("Unable to open fixture pipe") }
        let writer = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? writer.close() }
        try writer.write(contentsOf: Data([1]))
        XCTAssertThrowsError(try BoundedFile.read(file, limit: 0, reason: "Too large")) {
            XCTAssertTrue($0.localizedDescription.contains("Not a regular file"))
        }
    }
}
