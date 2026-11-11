import Analysis
import Assets
import Diagnostics
import FileIO
import Foundation
import Meshing
import XCTest

final class GLBBudgetTests: XCTestCase {
    func testImpossibleVertexBudgetRefusesBeforeLookingUpTexturesAndDoesNotOverflow() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("model.glb")
        let mesh = SurfaceMesh(faces: [face()], limitations: [])
        XCTAssertThrowsError(try SceneExport.glb(mesh, textures: [:], to: file, limit: 319)) { XCTAssertTrue($0 is ExportTooLarge) }
        for count in [-1, Int.max] {
            XCTAssertThrowsError(try SceneExport.glbVertexBytes(count, limit: Int.max)) { XCTAssertTrue($0 is ExportTooLarge) }
        }
        XCTAssertEqual(try SceneExport.glbVertexBytes(1, limit: 320), 288)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testExactFileBudgetIncludesHeadersPaddingJSONAndMaterialLayers() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        var blend = face()
        blend.layer = 1
        let opaque = SurfaceFace(points: Array(blend.points), uv: Array(blend.uv), texture: 0, color: blend.color, material: .init(alpha: .opaque))
        let mesh = SurfaceMesh(faces: [blend, opaque], limitations: [])
        let library = MaterialLibrary(textures: [.init(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: [:])
        let textures = try ExportImages.textures(library, used: [0])
        let first = root.appendingPathComponent("first.glb")
        try SceneExport.glb(mesh, textures: textures, to: first)
        let bytes = try Data(contentsOf: first)
        let exact = root.appendingPathComponent("exact.glb")
        try SceneExport.glb(mesh, textures: textures, to: exact, limit: bytes.count)
        XCTAssertEqual(try Data(contentsOf: exact), bytes)
        let original = Data("Keep this output".utf8)
        try original.write(to: exact)
        XCTAssertThrowsError(try SceneExport.glb(mesh, textures: textures, to: exact, limit: bytes.count - 1)) { XCTAssertTrue($0 is ExportTooLarge) }
        XCTAssertEqual(try Data(contentsOf: exact), original)
        func word(_ offset: Int) -> Int { bytes[offset..<offset + 4].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) } }
        XCTAssertEqual(word(0), 0x4654_6c67)
        XCTAssertEqual(word(8), bytes.count)
        let length = word(12)
        XCTAssertEqual(length % 4, 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes[20..<20 + length]) as? [String: Any])
        let materials = try XCTUnwrap(json["materials"] as? [[String: Any]])
        XCTAssertEqual(materials.compactMap { $0["alphaMode"] as? String }, ["OPAQUE", "BLEND"])
        XCTAssertEqual(materials.compactMap { ($0["extras"] as? [String: Any])?["structuraLayer"] as? Int }, [0, 1])
        let views = try XCTUnwrap(json["bufferViews"] as? [[String: Any]])
        XCTAssertTrue(views.allSatisfy { ($0["byteOffset"] as? Int).map { $0 % 4 == 0 } == true })
        XCTAssertEqual(word(20 + length) + length + 28, bytes.count)
    }

    func testBoundedRejectionRecordsItsTimeAndMemoryAfterMeshPreparation() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let mesh = SurfaceMesh(faces: Array(repeating: face(), count: 10_000), limitations: [])
        let before = try XCTUnwrap(ProcessMemory.read())
        let started = ContinuousClock.now
        XCTAssertThrowsError(try SceneExport.glb(mesh, textures: [:], to: root.appendingPathComponent("large.glb"), limit: 256 << 10)) {
            XCTAssertTrue($0 is ExportTooLarge)
        }
        let elapsed = started.duration(to: ContinuousClock.now)
        let after = try XCTUnwrap(ProcessMemory.read())
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let result: [String: Any] = [
            "faces": mesh.faces.count, "limit_bytes": 256 << 10, "seconds": seconds,
            "rss_before": before.residentBytes, "rss_after": after.residentBytes,
            "peak_rss_before": before.peakResidentBytes, "peak_rss_after": after.peakResidentBytes,
            "footprint_before": before.footprintBytes, "footprint_after": after.footprintBytes,
        ]
        print("GLB bounded rejection: " + String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
    }

    private func face() -> SurfaceFace {
        SurfaceFace(
            points: [.zero, .init(1, 0, 0), .init(1, 1, 0), .init(0, 1, 0)], uv: [.zero, .init(1, 0), .init(1, 1), .init(0, 1)],
            texture: 0, color: .init(repeating: 1), material: .init(alpha: .blend))
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
