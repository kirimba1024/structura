import Analysis
import Assets
import FileIO
import Formats
import Foundation
import Meshing
import WorldModel
import XCTest

final class USDZBudgetTests: XCTestCase {
    func testExactArchiveBudgetIncludesUTF8NamesPaddingAndDirectory() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("model.usdz")
        let names = (20...24).map { String(repeating: "a", count: $0 - 4) + ".png" } + ["材質.png"]
        for name in names {
            let files = [("model.usda", Data("#usda 1.0\n".utf8)), (name, Data([1, 2, 3]))]
            try USDZArchive.write(files, to: destination, limit: 4096)
            let bytes = try Data(contentsOf: destination)
            let archive = try ZipArchive(data: bytes)
            XCTAssertEqual(archive.entries.count, 2)
            for (name, expected) in files {
                XCTAssertEqual(try archive.read(name), expected)
                let entry = try XCTUnwrap(archive.entries[name])
                let nameBytes = Int(bytes[entry.offset + 26]) | Int(bytes[entry.offset + 27]) << 8
                let extraBytes = Int(bytes[entry.offset + 28]) | Int(bytes[entry.offset + 29]) << 8
                XCTAssertEqual((entry.offset + 30 + nameBytes + extraBytes) % 64, 0)
                XCTAssertEqual(entry.method, 0)
            }
            try USDZArchive.write(files, to: destination, limit: bytes.count)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
            XCTAssertThrowsError(try USDZArchive.write(files, to: destination, limit: bytes.count - 1)) {
                XCTAssertEqual(($0 as? ExportTooLarge)?.limit, bytes.count - 1)
            }
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
        }
    }

    func testFailedArchivePreflightKeepsDestinationAndCreatesNoTemporaryOutput() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("model.usdz")
        let original = Data("Previous export".utf8)
        try original.write(to: destination)
        for limit in [-1, 0, 21, 64, 100] {
            XCTAssertThrowsError(try USDZArchive.write([("model.usda", Data([1])), ("texture.png", Data([2]))], to: destination, limit: limit))
            XCTAssertEqual(try Data(contentsOf: destination), original)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["model.usdz"])
    }

    func testUSDAStopsWithinTheWriterBudgetAndKeepsTheSuccessfulText() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let face = SurfaceFace(
            points: [.zero, .init(1, 0, 0), .init(1, 1, 0), .init(0, 1, 0)], uv: [.zero, .init(1, 0), .init(1, 1), .init(0, 1)],
            texture: 0, color: .init(repeating: 1), material: BlockSurface.opaque.material)
        let mesh = SurfaceMesh(faces: Array(repeating: face, count: 32), limitations: [])
        let successful = root.appendingPathComponent("complete.usda")
        try SceneExport.usda(mesh, to: successful)
        let expected = try Data(contentsOf: successful)
        XCTAssertGreaterThan(expected.count, 512)
        let limited = root.appendingPathComponent("limited.usda")
        XCTAssertThrowsError(try SceneExport.usda(mesh, to: limited, limit: 512)) {
            XCTAssertEqual(($0 as? ExportTooLarge)?.limit, 512)
        }
        XCTAssertLessThanOrEqual(try Data(contentsOf: limited).count, 512)
        try SceneExport.usda(mesh, to: limited, limit: expected.count)
        XCTAssertEqual(try Data(contentsOf: limited), expected)
    }

    func testSmallModelPublishesAReadableUSDZAndRemovesStaging() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("model.usdz")
        try Data("Previous export".utf8).write(to: destination)
        let pixel: [UInt8] = [80, 80, 80, 255]
        let pixels = Array(repeating: pixel, count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: pixels)], layers: ["stone": 0])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let result = try ModelExport.write(value, materials: materials, to: destination, strict: false, replacing: true)
        XCTAssertEqual(result.files, [destination])
        let archive = try ZipArchive(data: Data(contentsOf: destination))
        let layer = try XCTUnwrap(archive.entries.first { $0.value.offset == 0 })
        XCTAssertTrue(["model.usda", "model.usdc"].contains(layer.key))
        XCTAssertFalse(try XCTUnwrap(archive.read(layer.key)).isEmpty)
        XCTAssertEqual(try XCTUnwrap(archive.read("texture-0.png")).prefix(8), Data([137, 80, 78, 71, 13, 10, 26, 10]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["model.usdz"])
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
