import Assets
import Formats
import Meshing
import TestSupport
import WorldModel
import XCTest

final class LegacyPlaceholderTests: XCTestCase {
    func testIncompleteVanillaUsesNormalShapesTexturesColorsAndSkullObjects() throws {
        let materials = try TestResources.java1211Materials()
        for (id, metadata) in [(64, 0), (64, 8), (175, 3), (175, 8), (144, 1), (144, 5)] {
            let marker = BlockState(name: LegacyBlockContext.unresolvedName, properties: ["id": String(id), "data": String(metadata)])
            let display = try XCTUnwrap(LegacyBlockContext.displayState(marker))
            let original = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [marker], indices: [0], objects: [])
            let resolved = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [display], indices: [0], objects: [])
            let mesh = try SurfaceMesh.build(original, materials: materials)
            let reference = try SurfaceMesh.build(resolved, materials: materials)
            XCTAssertFalse(mesh.faces.isEmpty, marker.identifier)
            XCTAssertEqual(mesh.faces.map { Array($0.points) }, reference.faces.map { Array($0.points) }, marker.identifier)
            XCTAssertEqual(mesh.faces.map(\.texture), reference.faces.map(\.texture), marker.identifier)
            XCTAssertTrue(mesh.faces.allSatisfy { $0.texture == -1 || $0.texture > 0 && $0.texture < materials.textures.count }, marker.identifier)
            if id == 144 { XCTAssertNotNil(materials.objects?.atlas.tiles["entity/skeleton/skeleton"]) }
            XCTAssertTrue(mesh.limitations.contains(marker.identifier), marker.identifier)
            XCTAssertEqual(materials.averageColor(for: marker), materials.averageColor(for: display))
            XCTAssertEqual(try ResourceTextureNames.block(marker, materials: materials), try ResourceTextureNames.block(display, materials: materials))
            XCTAssertFalse(try ResourceTextureNames.block(marker, materials: materials).isEmpty, marker.identifier)
            XCTAssertEqual(original.palette, [marker])
        }
    }

    func testPreservedNumericBlocksProduceVisibleOpaqueGeometry() throws {
        let state = BlockState(name: LegacyBlockContext.unresolvedName, properties: ["id": "4095", "data": "15"])
        let materials = MaterialLibrary(textures: [.init(name: "missing", rgba: Array(repeating: 255, count: 1024))], layers: [:])
        let block = RenderBlock(state: state, materials: materials)
        XCTAssertFalse(block.isAir)
        XCTAssertNotNil(block.fallback)
        XCTAssertTrue(block.approximate)
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: [])
        let mesh = try SurfaceMesh.build(value, materials: materials)
        XCTAssertEqual(mesh.faces.count, 6)
        XCTAssertEqual(mesh.bounds?.lower, SIMD3<Float>.zero)
        XCTAssertEqual(mesh.bounds?.upper, SIMD3<Float>(1, 1, 1))
    }
}
