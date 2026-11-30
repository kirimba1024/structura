import Assets
import Formats
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest
import simd

final class PreviewShadingTests: XCTestCase {
    func testPackedVertexKeepsExactColorShadeLightMotionAndLayersInFortyEightBytes() {
        XCTAssertEqual(MemoryLayout<PreviewVertex>.stride, 48)
        XCTAssertEqual(MemoryLayout<RenderPreviewVertex>.stride, 48)
        let color = SIMD4<Float>(0.1234567, 0.7654321, 0.3333333, 0.3141592)
        for flags: UInt32 in [0, RenderSurfaceOpaque, RenderSurfaceBlend | RenderSurfaceEmissive, 0x00ff_1fff] {
            for layer in [-1, 0, 65535] {
                for ambient: UInt32 in 0...3 {
                    let reference = RenderPackPreviewReference(7, RenderPreviewBillboardMask, 255)
                    let vertex = PreviewVertex(
                        position: SIMD4(0.125, -1.25, 3.5, Float(flags)), texture: SIMD4(0.2, 0.8, Float(layer), Float(reference)), color: color,
                        shade: 0.7312345, ambient: ambient)
                    XCTAssertEqual(vertex.position, SIMD4(0.125, -1.25, 3.5, Float(flags)))
                    XCTAssertEqual(vertex.texture, SIMD4(0.2, 0.8, Float(layer), Float(reference)))
                    XCTAssertEqual(vertex.color, color)
                    XCTAssertEqual(vertex.shade, 0.7312345)
                    XCTAssertEqual(vertex.ambient, ambient)
                    withUnsafeBytes(of: vertex) { bytes in
                        let packed = bytes.load(as: RenderPreviewVertex.self)
                        XCTAssertEqual(packed.pointShade, SIMD4(0.125, -1.25, 3.5, 0.7312345))
                        XCTAssertEqual(RenderPreviewVertexFlags(packed.style, packed.reference), flags)
                        XCTAssertEqual(RenderPreviewTexture(packed.style), Int32(layer))
                        XCTAssertEqual(RenderPreviewAmbient(packed.style), 1 - Float(ambient) * RenderAmbientStep)
                        XCTAssertEqual(packed.reference & RenderPreviewIntegerLimit, reference)
                        XCTAssertEqual(packed.color, color)
                    }
                }
            }
        }
    }

    func testTerrainPreviewAndLocalModelKeepNativeShadingSeparateFromTheirColor() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 8, y: 4, z: 8)
        let stone = try BlockCatalog.resolve("stone")
        let columns = MeshColumnsFixture.columns([point: stone, point + SIMD3(1, 1, 0): stone, point + SIMD3(1, 0, 1): stone], around: point)
        let column = try XCTUnwrap(columns[point.column])
        let terrain = TerrainMesher.build(column, neighbors: columns, materials: materials, cells: [point], merge: false)
        let preview = try PreviewBlocks.build(changed: [point], columns: columns, origin: point, materials: materials, check: {})
        XCTAssertTrue(preview.vertices.contains { $0.shade == 0.75 && $0.ambient > 0 })
        let faces = try (terrain.opaque + terrain.overlays + terrain.translucent).map {
            try SurfaceMesh.unpack($0, offset: SIMD3(-8, -4, -8), models: materials.models?.quads ?? [])
        }
        let model = try SelectionModel.build(SurfaceMesh(faces: faces, limitations: []), materials: materials)
        for vertices in [preview.vertices, model.opaque + model.overlays + model.translucent] {
            XCTAssertTrue(vertices.allSatisfy { $0.color == SIMD4(repeating: 1) })
            XCTAssertTrue(vertices.contains { $0.shade < 1 })
            XCTAssertTrue(vertices.contains { $0.ambient > 0 })
        }
        for face in faces {
            for corner in 0..<4 {
                let ambient = 1 - Float(face.previewAmbient(at: corner)) * RenderAmbientStep
                XCTAssertEqual(
                    face.color(at: corner),
                    SIMD4(
                        face.baseColor.x * face.shade * ambient, face.baseColor.y * face.shade * ambient,
                        face.baseColor.z * face.shade * ambient, face.baseColor.w))
            }
        }
        var builder = PreviewGeometry.Builder(origin: .zero)
        try builder.append(preview)
        let copied = try builder.geometry()
        XCTAssertEqual(copied.vertices.map(\.shade), preview.vertices.map(\.shade))
        XCTAssertEqual(copied.vertices.map(\.ambient), preview.vertices.map(\.ambient))
        XCTAssertEqual(copied.vertices.map(\.color), preview.vertices.map(\.color))
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        let standalone = try PreviewGeometry.placement(value, at: point, materials: materials)
        XCTAssertTrue(standalone.vertices.contains { $0.shade == 0.75 })
        XCTAssertTrue(standalone.vertices.allSatisfy { $0.color == SIMD4(repeating: 1) })
    }
}
