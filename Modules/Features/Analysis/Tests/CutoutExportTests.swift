import Analysis
import Assets
import CoreGraphics
import Foundation
import ImageIO
import Meshing
import XCTest

final class CutoutExportTests: XCTestCase {
    func testNativeLightingKeepsNeutralUnlitMaterialsWhenExportBakesTheirDiscard() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let surfaces = [
            SurfaceMaterial(alpha: .blend, cutoff: 0.1, emissive: true, fadesToBlack: true),
            .init(alpha: .blend, cutoff: 0.1, shaded: false, fadesToBlack: true, hurtOverlay: false),
        ]
        let faces = surfaces.map {
            SurfaceFace(
                points: [.zero, .init(1, 0, 0), .init(1, 1, 0), .init(0, 1, 0)], uv: [.zero, .zero, .zero, .zero], texture: 0, color: .init(repeating: 1),
                material: $0)
        }
        let mesh = ExportImages.prepared(.init(faces: faces, limitations: []))
        let prepared = try XCTUnwrap(mesh.faces.first)
        for (face, source) in zip(mesh.faces, surfaces) {
            XCTAssertEqual(face.material.emissive, source.emissive)
            XCTAssertEqual(face.material.shaded, source.shaded)
            XCTAssertEqual(face.material.fadesToBlack, source.fadesToBlack)
            XCTAssertEqual(face.material.usesHurtOverlay, source.usesHurtOverlay)
            XCTAssertEqual(face.material.cutoff, 0)
            XCTAssertEqual(face.material.alpha, .blend)
        }
        let glb = directory.appendingPathComponent("emissive.glb")
        try SceneExport.glb(mesh, textures: [prepared.texture: Data([1, 2, 3])], to: glb)
        let bytes = try Data(contentsOf: glb)
        let count = bytes[12..<16].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes[20..<20 + count]) as? [String: Any])
        XCTAssertEqual(root["extensionsUsed"] as? [String], ["KHR_materials_unlit"])
        let materials = try XCTUnwrap(root["materials"] as? [[String: Any]])
        XCTAssertEqual(materials.count, 2)
        for material in materials {
            XCTAssertEqual(material["alphaMode"] as? String, "BLEND")
            XCTAssertNotNil((material["extensions"] as? [String: Any])?["KHR_materials_unlit"])
            XCTAssertNotNil((material["extras"] as? [String: Any])?["structuraSurfaceFlags"])
        }
        let usd = directory.appendingPathComponent("emissive.usda")
        try SceneExport.usda(mesh, to: usd)
        let text = try String(contentsOf: usd, encoding: .utf8)
        XCTAssertTrue(text.contains("color3f inputs:diffuseColor = (0, 0, 0)"))
        XCTAssertTrue(text.contains("color3f inputs:emissiveColor.connect"))
    }

    func testExportBakesBlendDiscardAndOpacityCapWithoutTurningThemIntoMasks() throws {
        let levels: [UInt8] = [0, 24, 26, 127, 128, 255]
        let pixels: [UInt8] = (0..<256).flatMap { [60, 30, 90, levels[$0 % levels.count]] }
        let materials = MaterialLibrary(textures: [.init(name: "alpha", rgba: pixels)], layers: [:])
        let modes: [BlockSurface] = [.legacyTranslucent, .tripwire]
        let faces = modes.map {
            SurfaceFace(
                points: [.zero, .init(1, 0, 0), .init(1, 1, 0), .init(0, 1, 0)], uv: [.zero, .zero, .zero, .zero], texture: 0, color: .init(repeating: 1),
                material: $0.material)
        }
        let mesh = ExportImages.prepared(.init(faces: faces, limitations: []))
        let textures = try ExportImages.textures(materials, used: Set(mesh.faces.map(\.texture)))
        for (index, face) in mesh.faces.enumerated() {
            XCTAssertEqual(face.material.alpha, .blend)
            XCTAssertEqual(face.material.cutoff, 0)
            XCTAssertFalse(face.material.limitsOpacity)
            let data = try XCTUnwrap(textures[face.texture])
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            var decoded = [UInt8](repeating: 0, count: 16 * 16 * 4)
            let context = try XCTUnwrap(
                CGContext(
                    data: &decoded, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            let actual = (0..<6).map { decoded[$0 * 4 + 3] }
            XCTAssertEqual(actual, index == 0 ? [0, 24, 26, 127, 128, 158] : [0, 0, 26, 127, 128, 255])
        }
    }

    func testExplicitMaterialAndLayersSurviveGLBAndUSDWithFullTintAlpha() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let modes: [BlockSurface] = [.opaque, .cutout, .cutoutMipped, .translucent, .tripwire]
        let faces = modes.enumerated().map { index, mode in
            var face = SurfaceFace(
                points: [.init(0, 0, 0), .init(1, 0, 0), .init(1, 1, 0), .init(0, 1, 0)], uv: [.zero, .init(1, 0), .init(1, 1), .init(0, 1)],
                texture: 0, color: .init(repeating: 1), material: mode.material)
            face.layer = UInt8(index)
            return face
        }
        let mesh = SurfaceMesh(faces: faces, limitations: [])
        let file = directory.appendingPathComponent("surfaces.glb")
        try SceneExport.glb(mesh, textures: [0: Data([1, 2, 3])], to: file)
        let data = try Data(contentsOf: file)
        let size = data[12..<16].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<20 + size]) as? [String: Any])
        let materials = try XCTUnwrap(root["materials"] as? [[String: Any]])
        let textures = try XCTUnwrap(root["textures"] as? [[String: Int]])
        XCTAssertEqual(materials.compactMap { $0["alphaMode"] as? String }, ["OPAQUE", "MASK", "MASK", "BLEND", "BLEND"])
        XCTAssertTrue(materials.allSatisfy { $0["doubleSided"] as? Bool == false })
        XCTAssertEqual(materials.compactMap { ($0["extras"] as? [String: Any])?["structuraLayer"] as? Int }, [0, 1, 2, 3, 4])
        for (index, material) in materials.enumerated() {
            let pbr = try XCTUnwrap(material["pbrMetallicRoughness"] as? [String: Any])
            let texture = try XCTUnwrap(pbr["baseColorTexture"] as? [String: Int])
            let id = try XCTUnwrap(texture["index"])
            XCTAssertEqual(textures[id]["sampler"], modes[index].material.mipmapped ? 1 : 0)
        }
        let usd = directory.appendingPathComponent("surfaces.usda")
        try SceneExport.usda(mesh, to: usd)
        let text = try String(contentsOf: usd, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "bool doubleSided = false").count - 1, 5)
        XCTAssertTrue(text.contains("float inputs:opacity = 1"))
        XCTAssertEqual(text.components(separatedBy: "float inputs:opacityThreshold = 0.0").count - 1, 3)
        XCTAssertTrue(text.contains("custom int structuraLayer = 4"))
    }

    func testSharedObjectTextureKeepsSeparateNativeAndDefaultCutoutMaterials() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var face = SurfaceFace(
            points: [.init(0, 0, 0), .init(1, 0, 0), .init(1, 1, 0), .init(0, 1, 0)],
            uv: [.zero, .init(1, 0), .init(1, 1), .init(0, 1)], texture: -1, color: .init(repeating: 1))
        var faces = [face]
        face.lowAlphaCutoff = true
        faces.append(face)
        let mesh = SurfaceMesh(faces: faces, limitations: [])
        let file = directory.appendingPathComponent("cutout.glb")
        try SceneExport.glb(mesh, textures: [-1: Data([1, 2, 3])], to: file)
        let data = try Data(contentsOf: file)
        let size = data[12..<16].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<20 + size]) as? [String: Any])
        let materials = try XCTUnwrap(root["materials"] as? [[String: Any]])
        XCTAssertEqual(materials.count, 2)
        XCTAssertEqual(Set(materials.compactMap { $0["alphaMode"] as? String }), ["MASK"])
        XCTAssertTrue(materials.allSatisfy { $0["doubleSided"] as? Bool == true })
        let thresholds = materials.compactMap { $0["alphaCutoff"] as? Double }.sorted()
        XCTAssertEqual(thresholds.count, 2)
        XCTAssertEqual(thresholds[0], 0.1, accuracy: 0.000001)
        XCTAssertEqual(thresholds[1], 0.5, accuracy: 0.000001)
        let usd = directory.appendingPathComponent("cutout.usda")
        try SceneExport.usda(mesh, to: usd)
        let text = try String(contentsOf: usd, encoding: .utf8)
        XCTAssertTrue(text.contains("float inputs:opacityThreshold = 0.1"))
        XCTAssertTrue(text.contains("float inputs:opacityThreshold = 0.5"))
    }
}
