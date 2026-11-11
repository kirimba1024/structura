import Analysis
import Assets
import FileIO
import ImageIO
import MapsCore
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ExportPublicationTests: XCTestCase {
    func testFailureAtEachInstallationStepLeavesPublishedResultsWithoutBackups() throws {
        for failingStep in 0..<3 {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let staging = root.appendingPathComponent("staging")
            let targets = ["textures/texture.png", "model.mtl", "model.obj"].map { root.appendingPathComponent($0) }
            let published = [root.appendingPathComponent("textures")] + Array(targets.dropFirst())
            for target in targets {
                try DurableFile.write(Data("old".utf8), to: target)
                try DurableFile.write(Data("new".utf8), to: staging.appendingPathComponent(target.path.replacingOccurrences(of: root.path + "/", with: "")))
            }
            XCTAssertThrowsError(
                try ExportPublication.install(published, from: staging, replacing: true) { index in
                    if index == failingStep { throw WorldError.invalid("Injected install failure") }
                })
            for (index, target) in targets.enumerated() {
                XCTAssertEqual(try Data(contentsOf: target), Data((index <= failingStep ? "new" : "old").utf8))
            }
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".structura-export-backup-") })
        }
    }

    func testExistingDestinationRejectsExportBeforePublishingAnyFiles() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging")
        let first = root.appendingPathComponent("first.obj")
        let second = root.appendingPathComponent("second.mtl")
        for target in [first, second] { try DurableFile.write(Data("export".utf8), to: staging.appendingPathComponent(target.lastPathComponent)) }
        try DurableFile.write(Data("external".utf8), to: second)
        XCTAssertThrowsError(try ExportPublication.install([first, second], from: staging, replacing: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: second), Data("external".utf8))
    }

    func testOBJOpacityUsesAlphaInsteadOfTextureBrightness() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let pixels: [UInt8] = Array(repeating: [10, 20, 30, 128], count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: pixels)], layers: ["stone": 0])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let model = root.appendingPathComponent("stone.obj")
        _ = try ModelExport.write(value, materials: materials, to: model, strict: false, replacing: false)
        let companions = ModelExport.Companions(model)
        let mtl = try String(contentsOf: companions.materials, encoding: .utf8)
        XCTAssertTrue(mtl.contains("map_d " + companions.textures.lastPathComponent + "/texture-0-opacity.png"))
        let file = companions.textures.appendingPathComponent("texture-0-opacity.png")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(Array(bytes.prefix(4)), [128, 128, 128, 255])
    }

    func testInvalidClipboardCannotReplaceExistingExport() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("stone.obj")
        try DurableFile.write(Data("original".utf8), to: file)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let invalid = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState.air], indices: [3], objects: [])
        XCTAssertThrowsError(try ModelExport.write(invalid, materials: materials, to: file, strict: false, replacing: true))
        XCTAssertEqual(try Data(contentsOf: file), Data("original".utf8))
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
