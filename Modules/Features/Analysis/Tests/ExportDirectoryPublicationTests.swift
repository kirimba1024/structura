import Analysis
import Foundation
import XCTest

final class ExportDirectoryPublicationTests: XCTestCase {
    func testFailedDirectoryReplacementKeepsBothTheExistingExportAndStagedFiles() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging")
        let source = staging.appendingPathComponent("textures")
        let target = source.appendingPathComponent("output/textures")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let old = target.appendingPathComponent("old.png")
        let new = source.appendingPathComponent("new.png")
        try Data("old".utf8).write(to: old)
        try Data("new".utf8).write(to: new)

        XCTAssertThrowsError(try ExportPublication.install([target], from: staging, replacing: true))
        XCTAssertEqual(try Data(contentsOf: old), Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf: new), Data("new".utf8))
    }

    func testSuccessfulDirectoryReplacementPublishesOnlyTheNewTextures() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging")
        let target = root.appendingPathComponent("textures")
        let source = staging.appendingPathComponent("textures")
        for directory in [target, source] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data("old".utf8).write(to: target.appendingPathComponent("old.png"))
        try Data("new".utf8).write(to: source.appendingPathComponent("new.png"))

        try ExportPublication.install([target], from: staging, replacing: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), ["new.png"])
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("new.png")), Data("new".utf8))
    }

    func testDirectoryConflictWithoutReplacementKeepsBothVersions() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging")
        let target = root.appendingPathComponent("textures")
        let source = staging.appendingPathComponent("textures")
        for directory in [target, source] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data("old".utf8).write(to: target.appendingPathComponent("texture.png"))
        try Data("new".utf8).write(to: source.appendingPathComponent("texture.png"))

        XCTAssertThrowsError(try ExportPublication.install([target], from: staging, replacing: false))
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("texture.png")), Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("texture.png")), Data("new".utf8))
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-export-publication-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
