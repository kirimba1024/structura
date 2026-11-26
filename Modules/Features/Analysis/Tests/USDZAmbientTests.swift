import Analysis
import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

final class USDZAmbientTests: XCTestCase {
    func testUniformAmbientMultipliesRGBOnceAndKeepsTintAlphaInSeparateMaterials() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let faces = [face(ambient: [0.5, 0.5, 0.5, 0.5]), face(ambient: [0.25, 0.25, 0.25, 0.25])]
        let mesh = SurfaceMesh(faces: faces, limitations: [])
        XCTAssertNil(ModelFormat.usdz.loss(for: mesh))
        let file = directory.appendingPathComponent("uniform.usda")
        try SceneExport.usda(mesh, to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "def Mesh ").count - 1, 2)
        XCTAssertTrue(text.contains("float4 inputs:scale = (0.4, 0.3, 0.2, 0.3)"))
        XCTAssertTrue(text.contains("float4 inputs:scale = (0.2, 0.15, 0.1, 0.3)"))
        for source in faces {
            XCTAssertEqual(SceneExport.usdaColor(source), source.color(at: 0))
            for color in try glbColors(SurfaceMesh(faces: [source], limitations: []), directory: directory) {
                XCTAssertEqual(color, source.color(at: 0))
            }
        }
    }

    func testDifferentCornerColorsHaveAnExplicitUSDZLossAndStayExactInGLB() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = face(ambient: [0.2, 0.4, 0.8, 1])
        let mesh = SurfaceMesh(faces: [source], limitations: [])
        XCTAssertNil(SceneExport.usdaColor(source))
        let loss = try XCTUnwrap(ModelFormat.usdz.loss(for: mesh))
        XCTAssertTrue(loss.contains("corner shading"))
        XCTAssertTrue(loss.contains("GLB"))
        XCTAssertNil(ModelFormat.glb.loss(for: mesh))
        let colors = try glbColors(mesh, directory: directory)
        XCTAssertEqual(colors, [0, 1, 2, 0, 2, 3].map { source.color(at: $0) })
        XCTAssertEqual(Set(colors.map(\.w)), [source.color.w])
        let result = ModelExportResult(files: [], simplified: [], loss: loss)
        XCTAssertEqual(result.warnings, [loss])
    }

    func testNeutralAndInvisibleColorDifferencesDoNotCreateFalseLosses() {
        for ambient in [nil, [1, 1, 1, 1], [0.5, 0.5, 0.5, 0.5]] as [[Float]?] {
            XCTAssertNil(ModelFormat.usdz.loss(for: .init(faces: [face(ambient: ambient)], limitations: [])))
        }
        let black = face(ambient: [0.2, 0.4, 0.8, 1], color: SIMD4(0, 0, 0, 0.3))
        XCTAssertEqual(SceneExport.usdaColor(black), SIMD4(0, 0, 0, 0.3))
        XCTAssertNil(ModelFormat.usdz.loss(for: .init(faces: [black], limitations: [])))
    }

    func testThreeBlockCornerRejectsStrictUSDZBeforePublicationAndWarnsWhenAllowed() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let materials = try TestResources.java1211Materials()
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 2, 2), palette: [.air, .init(name: "minecraft:stone", properties: [:])],
            indices: [1, 1, 0, 0, 1, 0, 0, 0], objects: [])
        let mesh = ExportImages.prepared(try SurfaceMesh.build(value, materials: materials))
        XCTAssertTrue(mesh.limitations.isEmpty, mesh.limitations.joined(separator: ", "))
        XCTAssertTrue(mesh.faces.contains { SceneExport.usdaColor($0) == nil })
        let destination = directory.appendingPathComponent("corner.usdz")
        let previous = Data("Previous export".utf8)
        try previous.write(to: destination)
        XCTAssertThrowsError(try ModelExport.write(value, materials: materials, to: destination, strict: true, replacing: true)) {
            XCTAssertTrue($0.localizedDescription.contains("corner shading"), $0.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: destination), previous)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["corner.usdz"])
        let result = try ModelExport.write(value, materials: materials, to: destination, strict: false, replacing: true)
        XCTAssertEqual(result.loss, ModelFormat.usdz.loss(for: mesh))
        XCTAssertEqual(result.warnings, [try XCTUnwrap(result.loss)])
        let text = try archiveText(destination, directory: directory)
        XCTAssertTrue(text.contains("UsdPreviewSurface"))
        XCTAssertTrue(text.contains("UsdUVTexture"))
        let glb = directory.appendingPathComponent("corner.glb")
        let exact = try ModelExport.write(value, materials: materials, to: glb, strict: true, replacing: false)
        XCTAssertTrue(exact.warnings.isEmpty)
        XCTAssertNil(exact.loss)
    }

    func testIsolatedBlockStillExportsStrictUSDZWithoutAnAmbientWarning() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let materials = try TestResources.java1211Materials()
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let destination = directory.appendingPathComponent("block.usdz")
        let result = try ModelExport.write(value, materials: materials, to: destination, strict: true, replacing: false)
        XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertNil(result.loss)
        XCTAssertTrue(try archiveText(destination, directory: directory).contains("UsdUVTexture"))
    }

    private func face(ambient: [Float]?, color: SIMD4<Float> = SIMD4(0.8, 0.6, 0.4, 0.3)) -> SurfaceFace {
        SurfaceFace(
            points: [.zero, SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: [.zero, SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)],
            texture: 0, color: color, ambient: ambient, material: .init(alpha: .blend))
    }

    private func glbColors(_ mesh: SurfaceMesh, directory: URL) throws -> [SIMD4<Float>] {
        let file = directory.appendingPathComponent("colors.glb")
        try SceneExport.glb(mesh, textures: [0: Data([1, 2, 3])], to: file)
        let data = try Data(contentsOf: file)
        func integer(_ offset: Int) -> Int { (0..<4).reduce(0) { $0 | Int(data[offset + $1]) << ($1 * 8) } }
        let size = integer(12)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<20 + size]) as? [String: Any])
        let meshes = try XCTUnwrap(root["meshes"] as? [[String: Any]])
        let primitives = try XCTUnwrap(meshes.first?["primitives"] as? [[String: Any]])
        let attributes = try XCTUnwrap(primitives.first?["attributes"] as? [String: Int])
        let accessors = try XCTUnwrap(root["accessors"] as? [[String: Any]])
        let accessor = accessors[try XCTUnwrap(attributes["COLOR_0"])]
        let views = try XCTUnwrap(root["bufferViews"] as? [[String: Int]])
        let view = views[try XCTUnwrap(accessor["bufferView"] as? Int)]
        let start = 28 + size + (view["byteOffset"] ?? 0) + (accessor["byteOffset"] as? Int ?? 0)
        let stride = try XCTUnwrap(view["byteStride"])
        return try (0..<XCTUnwrap(accessor["count"] as? Int)).map { index in
            SIMD4<Float>((0..<4).map { Float(bitPattern: UInt32(integer(start + index * stride + $0 * 4))) })
        }
    }

    private func archiveText(_ file: URL, directory: URL) throws -> String {
        let archive = try ZipArchive(data: Data(contentsOf: file))
        let entry = try XCTUnwrap(archive.entries.first { $0.value.offset == 0 })
        let bytes = try XCTUnwrap(archive.read(entry.key))
        if entry.key.hasSuffix(".usda") { return String(decoding: bytes, as: UTF8.self) }
        XCTAssertTrue(entry.key.hasSuffix(".usdc"))
        let binary = directory.appendingPathComponent("verify.usdc")
        try bytes.write(to: binary)
        let text = directory.appendingPathComponent("verify.usda")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/usdcat")
        process.arguments = [binary.path, "--out", text.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return try String(contentsOf: text, encoding: .utf8)
    }

    private func folder() throws -> URL {
        let result = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: false)
        return result
    }
}
