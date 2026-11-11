import Assets
import Meshing
import Metal
import Rendering
import WorldModel
import XCTest

@MainActor final class PreparedPreviewLifetimeTests: XCTestCase {
    func testReferencesKeepBuffersAtTheirRendererAndReleaseCancelledPreparations() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let other = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let geometry = PreviewGeometry(vertices: [], origin: .zero, changedCells: 1, replacedBlocks: [.zero])
        var ready = try await renderer.prepareEditorPreview(geometry)
        weak let buffer = renderer.resolvePreview(ready)?.mask.buffer
        XCTAssertNotNil(buffer)
        XCTAssertNil(other.resolvePreview(ready))
        var moved = ready?.placed(at: .init(x: 16, y: 0, z: 0), size: SIMD3(repeating: 1), remeshColumns: [])
        ready = nil
        _ = renderer.resolvePreview(nil)
        XCTAssertNotNil(buffer)
        XCTAssertEqual(renderer.resolvePreview(moved)?.origin, .init(x: 16, y: 0, z: 0))
        moved = nil
        _ = renderer.resolvePreview(nil)
        XCTAssertNil(buffer)

        ready = try await renderer.prepareEditorPreview(geometry)
        let isolation = try await renderer.prepareEditorIsolation([])
        XCTAssertNotNil(renderer.resolvePreview(ready))
        XCTAssertNotNil(renderer.resolveIsolation(isolation))
        XCTAssertNil(other.resolveIsolation(isolation))
        await renderer.finish()
        XCTAssertNil(renderer.resolvePreview(ready))
        XCTAssertNil(renderer.resolveIsolation(isolation))
        await other.finish()
    }
}
