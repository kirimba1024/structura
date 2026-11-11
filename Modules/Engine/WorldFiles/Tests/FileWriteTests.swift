import FileIO
import Foundation
import WorldFiles
import XCTest

final class FileWriteTests: XCTestCase {
    func testNewFileThenCheckedReplacementAndRemoval() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("output")
        let first = FileWrite(file: file, data: Data([1]), expected: nil)
        try first.install()
        XCTAssertTrue(try first.wasInstalled())
        let replacement = FileWrite(file: file, data: Data([2]), expected: try DurableFile.digest(file))
        try replacement.install()
        XCTAssertTrue(try replacement.wasInstalled())
        XCTAssertFalse(try first.wasInstalled())
        let removal = FileWrite(file: file, data: nil, expected: try DurableFile.digest(file))
        try removal.install()
        XCTAssertTrue(try removal.wasInstalled())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testNewWritePreservesEveryOccupiedDestination() throws {
        for kind in ["file", "directory", "link"] {
            let folder = try folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent("output")
            let missing = folder.appendingPathComponent("missing")
            let write = FileWrite(file: file, data: Data([9]), expected: nil)
            try write.check()
            switch kind {
            case "file": try Data([1, 2]).write(to: file)
            case "directory": try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            default: try FileManager.default.createSymbolicLink(at: file, withDestinationURL: missing)
            }
            XCTAssertThrowsError(try write.install())
            switch kind {
            case "file": XCTAssertEqual(try Data(contentsOf: file), Data([1, 2]))
            case "directory": XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.path), [])
            default:
                XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), missing.path)
                XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["output"])
        }
    }

    func testChangedSourceRefusesReplacementAndRemoval() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("output")
        try Data([1]).write(to: file)
        let expected = try DurableFile.digest(file)
        try Data([2]).write(to: file)
        for data in [Data([3]), nil] as [Data?] {
            XCTAssertThrowsError(try FileWrite(file: file, data: data, expected: expected).install())
            XCTAssertEqual(try Data(contentsOf: file), Data([2]))
        }
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
