import XCTest
import ImageIO
@testable import Structura

final class ExportPublicationTests: XCTestCase {
    func testFailureAtEveryInstallationStepRestoresAllPreviousFiles() throws {
        for failingStep in 0..<3 {
            let root = try folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let staging = root.appendingPathComponent("staging")
            let targets = ["textures/texture.png","model.mtl","model.obj"].map { root.appendingPathComponent($0) }
            let published = [root.appendingPathComponent("textures")]+Array(targets.dropFirst())
            for target in targets {
                try DurableFile.write(Data("old".utf8),to: target)
                try DurableFile.write(Data("new".utf8),to: staging.appendingPathComponent(target.path.replacingOccurrences(of: root.path+"/",with: "")))
            }
            XCTAssertThrowsError(try ExportPublication.install(published,from: staging,replacing: true) { index in
                if index == failingStep { throw WorldError.invalid("Injected install failure") }
            })
            for target in targets { XCTAssertEqual(try Data(contentsOf: target),Data("old".utf8)) }
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".structura-export-backup-") })
        }
    }

    func testNewDestinationAppearingDuringExportIsKeptAndEarlierFilesAreRolledBack() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging"),first = root.appendingPathComponent("first.obj"),second = root.appendingPathComponent("second.mtl")
        for target in [first,second] { try DurableFile.write(Data("export".utf8),to: staging.appendingPathComponent(target.lastPathComponent)) }
        try DurableFile.write(Data("external".utf8),to: second)
        XCTAssertThrowsError(try ExportPublication.install([first,second],from: staging,replacing: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: second),Data("external".utf8))
    }

    func testRollbackFailureKeepsOriginalFilesOutsideDisposableStaging() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging"),target = root.appendingPathComponent("model.obj")
        try DurableFile.write(Data("old".utf8),to: target)
        try DurableFile.write(Data("new".utf8),to: staging.appendingPathComponent(target.lastPathComponent))
        XCTAssertThrowsError(try ExportPublication.install([target],from: staging,replacing: true) { _ in
            try DurableFile.write(Data("occupied".utf8),to: staging.appendingPathComponent(target.lastPathComponent))
            throw WorldError.invalid("Injected install failure")
        }) { error in XCTAssertTrue(error.localizedDescription.contains("Previous files are kept")) }
        try FileManager.default.removeItem(at: staging)
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root,includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix(".structura-export-backup-") })
        XCTAssertEqual(try Data(contentsOf: backup.appendingPathComponent("model.obj")),Data("old".utf8))
    }

    func testOBJOpacityUsesAlphaInsteadOfTextureBrightness() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let pixels: [UInt8] = Array(repeating: [10,20,30,128],count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: pixels)],layers: ["stone":0])
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [BlockState(name: "minecraft:stone",properties: [:])],indices: [0],objects: [])
        _ = try ModelExport.write(value,materials: materials,to: root.appendingPathComponent("stone.obj"),strict: false,replacing: false)
        let mtl = try String(contentsOf: root.appendingPathComponent("stone.mtl"),encoding: .utf8)
        XCTAssertTrue(mtl.contains("map_d stone-textures/texture-0-opacity.png"))
        let file = root.appendingPathComponent("stone-textures/texture-0-opacity.png")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL,nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source,0,nil))
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(Array(bytes.prefix(4)),[128,128,128,255])
    }

    func testInvalidClipboardCannotReplaceExistingExport() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("stone.obj")
        try DurableFile.write(Data("original".utf8),to: file)
        let materials = MaterialLibrary(textures: [],layers: [:])
        let invalid = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [BlockState.air],indices: [3],objects: [])
        XCTAssertThrowsError(try ModelExport.write(invalid,materials: materials,to: file,strict: false,replacing: true))
        XCTAssertEqual(try Data(contentsOf: file),Data("original".utf8))
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories: true)
        return root
    }
}
