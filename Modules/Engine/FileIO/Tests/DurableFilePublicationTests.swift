import CryptoKit
import Darwin
import Dispatch
import FileIO
import Foundation
import Synchronization
import XCTest

final class DurableFilePublicationTests: XCTestCase {
    func testDigestDistinguishesMissingEmptyAndUnreadableInputs() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("input")
        XCTAssertNil(try DurableFile.digest(file))
        try Data().write(to: file)
        XCTAssertEqual(try DurableFile.digest(file), Data(SHA256.hash(data: Data())))
        XCTAssertThrowsError(try DurableFile.digest(file.appendingPathComponent("child")))
        XCTAssertThrowsError(try DurableFile.digest(root))
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertEqual(try DurableFile.digest(link), try DurableFile.digest(file))
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try DurableFile.digest(link))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), file.path)
    }

    func testCreateRefusesAFileLinkOrDirectoryThatArrivedAfterPreparation() throws {
        for kind in ["file", "link", "directory"] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let output = root.appendingPathComponent("output")
            let staged = root.appendingPathComponent("staged")
            let external = root.appendingPathComponent("external")
            let original = Data("External data".utf8)
            let replacement = Data("Prepared result".utf8)
            try replacement.write(to: staged)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            try original.write(to: external)
            if kind == "link" {
                try FileManager.default.createSymbolicLink(at: output, withDestinationURL: external)
            } else if kind == "directory" {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
                try original.write(to: output.appendingPathComponent("notes"))
            } else {
                try original.write(to: output)
            }
            XCTAssertThrowsError(try DurableFile.publish(staged, to: output, publication: .create))
            XCTAssertEqual(try Data(contentsOf: staged), replacement)
            XCTAssertEqual(try Data(contentsOf: external), original)
            XCTAssertEqual(try Data(contentsOf: kind == "directory" ? output.appendingPathComponent("notes") : output), original)
            if kind == "link" { XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: output.path), external.path) }
        }
    }

    func testConcurrentCreatorsHaveOneWinnerAndCleanTheirTemporaryFiles() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("output")
        let results = Mutex<[Int]>([])
        let errors = Mutex<[String]>([])
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            do {
                try DurableFile.write(Data([UInt8(index)]), to: file, publication: .create)
                results.withLock { $0.append(index) }
            } catch {
                let failure = error as NSError
                errors.withLock { $0.append(failure.domain + ":" + String(failure.code)) }
            }
        }
        let winners = results.withLock { $0 }
        XCTAssertEqual(winners.count, 1)
        XCTAssertEqual(errors.withLock { $0 }, [NSPOSIXErrorDomain + ":" + String(EEXIST)])
        XCTAssertEqual(try Data(contentsOf: file), Data(winners.map(UInt8.init)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["output"])
    }

    func testDanglingLinkIsPreservedAndDefaultReplacementStillReplacesAFile() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("missing")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try DurableFile.write(Data([1]), to: link, publication: .create))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let file = root.appendingPathComponent("replace")
        try DurableFile.write(Data([1]), to: file, publication: .create)
        try DurableFile.write(Data([2]), to: file)
        XCTAssertEqual(try Data(contentsOf: file), Data([2]))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".structura-write-") })
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
