import Analysis
import Foundation
import Meshing
import XCTest

final class CutoutExportTests: XCTestCase {
    func testSharedObjectTextureKeepsSeparateNativeAndDefaultCutoutMaterials() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var face = SurfaceFace(points: [.init(0,0,0),.init(1,0,0),.init(1,1,0),.init(0,1,0)],
            uv: [.zero,.init(1,0),.init(1,1),.init(0,1)],texture: -1,color: .init(repeating: 1))
        var faces = [face]
        face.lowAlphaCutoff = true;faces.append(face)
        let mesh = SurfaceMesh(faces: faces,limitations: []),file = directory.appendingPathComponent("cutout.glb")
        try SceneExport.glb(mesh,textures: [-1:Data([1,2,3])],to: file)
        let data = try Data(contentsOf: file)
        let size = data[12..<16].enumerated().reduce(0) { $0 | Int($1.element)<<($1.offset*8) }
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<20+size]) as? [String:Any])
        let materials = try XCTUnwrap(root["materials"] as? [[String:Any]])
        XCTAssertEqual(materials.count,2)
        XCTAssertEqual(Set(materials.compactMap { $0["alphaMode"] as? String }),["MASK"])
        XCTAssertTrue(materials.allSatisfy { $0["doubleSided"] as? Bool == true })
        let thresholds = materials.compactMap { $0["alphaCutoff"] as? Double }.sorted()
        XCTAssertEqual(thresholds.count,2)
        XCTAssertEqual(thresholds[0],0.1,accuracy: 0.000001)
        XCTAssertEqual(thresholds[1],0.5,accuracy: 0.000001)
        let usd = directory.appendingPathComponent("cutout.usda")
        try SceneExport.usda(mesh,to: usd)
        let text = try String(contentsOf: usd,encoding: .utf8)
        XCTAssertTrue(text.contains("float inputs:opacityThreshold = 0.1"))
        XCTAssertTrue(text.contains("float inputs:opacityThreshold = 0.5"))
    }
}
