import Analysis
import Assets
import Foundation
import Voxel
import WorldModel
import XCTest

final class OBJDestinationTests: XCTestCase {
    func testDirectoriesWithTextureNamesKeepTheirContentsAndExistingExport() throws {
        for name in ["texture-7.png", "texture-7-opacity.png", "objects.png", "objects-opacity.png", ".DS_Store"] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("model.obj")
            let original = try existingExport(file)
            let directory = ModelExport.Companions(file).textures.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let notes = directory.appendingPathComponent("notes.txt")
            let contents = Data("Keep my work".utf8)
            try contents.write(to: notes)

            XCTAssertThrowsError(try export(file)) { XCTAssertTrue($0.localizedDescription.contains("choose another name")) }
            XCTAssertEqual(try Data(contentsOf: notes), contents, name)
            try assertUnchanged(original)
        }
    }

    func testForeignTextureLikeFilenamesKeepTheirContentsAndExistingExport() throws {
        for name in ["texture-notes.png", "texture-1-backup.png", "texture--1.png", "texture-01.png", "texture-99999999999999999999999.png"] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("model.obj")
            let original = try existingExport(file)
            let foreign = ModelExport.Companions(file).textures.appendingPathComponent(name)
            let contents = Data("Keep this file".utf8)
            try contents.write(to: foreign)

            XCTAssertThrowsError(try export(file)) { XCTAssertTrue($0.localizedDescription.contains("holds other files")) }
            XCTAssertEqual(try Data(contentsOf: foreign), contents, name)
            try assertUnchanged(original)
        }
    }

    func testTextureLinksAreKeptWithoutFollowingTheirTargets() throws {
        for kind in ["file", "directory", "missing"] {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("model.obj")
            let original = try existingExport(file)
            let target = root.appendingPathComponent("external")
            let contents = Data("Keep external data".utf8)
            if kind == "file" { try contents.write(to: target) }
            if kind == "directory" {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                try contents.write(to: target.appendingPathComponent("notes.txt"))
            }
            let link = ModelExport.Companions(file).textures.appendingPathComponent("texture-7.png")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

            XCTAssertThrowsError(try export(file))
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path, kind)
            if kind != "missing" {
                XCTAssertEqual(try Data(contentsOf: kind == "file" ? target : target.appendingPathComponent("notes.txt")), contents)
            }
            try assertUnchanged(original)
        }
    }

    func testTextureFolderLinkIsKeptWithItsExternalFiles() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("model.obj")
        let original = try existingExport(file)
        let textures = ModelExport.Companions(file).textures
        let target = root.appendingPathComponent("external-textures")
        try FileManager.default.moveItem(at: textures, to: target)
        try FileManager.default.createSymbolicLink(at: textures, withDestinationURL: target)

        XCTAssertThrowsError(try export(file))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: textures.path), target.path)
        try assertUnchanged(original)
        for (url, bytes) in original where url.deletingLastPathComponent().path == textures.path {
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(url.lastPathComponent)), bytes)
        }
    }

    func testRecognizedRegularFilesCanBeReplacedAndUnusedTexturesAreRemoved() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("model.obj")
        let original = try existingExport(file)
        let textures = ModelExport.Companions(file).textures
        for name in ["texture-7.png", "texture-7-opacity.png", "objects.png", "objects-opacity.png", ".DS_Store"] {
            try Data("Old export".utf8).write(to: textures.appendingPathComponent(name))
        }

        XCTAssertEqual(try export(file).files.count, 3)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: textures.path)), ["texture-0.png", "texture-0-opacity.png"])
        let image = textures.appendingPathComponent("texture-0.png")
        XCTAssertNotEqual(try Data(contentsOf: image), original[image])
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".structura-export-") })
    }

    private func export(_ file: URL, color: UInt8 = 80) throws -> ModelExportResult {
        let pixels = Array(repeating: [color, color, color, UInt8(255)], count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: pixels)], layers: ["stone": 0])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        return try ModelExport.write(value, materials: materials, to: file, strict: false, replacing: true)
    }

    private func existingExport(_ file: URL) throws -> [URL: Data] {
        _ = try export(file, color: 180)
        let companions = ModelExport.Companions(file)
        let files = [file, companions.materials] + ["texture-0.png", "texture-0-opacity.png"].map { companions.textures.appendingPathComponent($0) }
        return try Dictionary(uniqueKeysWithValues: files.map { ($0, try Data(contentsOf: $0)) })
    }

    private func assertUnchanged(_ original: [URL: Data], file: StaticString = #filePath, line: UInt = #line) throws {
        for (url, bytes) in original { XCTAssertEqual(try Data(contentsOf: url), bytes, url.path, file: file, line: line) }
        let model = try XCTUnwrap(original.keys.first { $0.pathExtension == "obj" }, file: file, line: line)
        let names = try FileManager.default.contentsOfDirectory(atPath: model.deletingLastPathComponent().path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".structura-export-") }, file: file, line: line)
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
