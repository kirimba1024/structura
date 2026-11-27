import Assets
import Meshing
import RenderStyle
import XCTest
import simd

final class TextureAlphaRasterTests: XCTestCase {
    func testBlendMinificationKeepsQuarterAlphaAndCutoutUsesItsOwnChain() throws {
        let pixels = (0..<256).flatMap { i -> [UInt8] in [0, 255, 0, i % 16 % 2 == 0 && i / 16 % 2 == 0 ? 255 : 0] }
        let materials = MaterialLibrary(textures: [.init(name: "shared", rgba: pixels)], layers: [:])
        let blend = SurfaceMaterial(flags: RenderSurfaceTwoSided | RenderSurfaceBlend | RenderSurfaceMipmap)
        let cutout = SurfaceMaterial(flags: RenderSurfaceTwoSided | RenderSurfaceMipmap)
        for (material, alpha) in [(blend, UInt8(64)), (cutout, UInt8(255))] {
            let image = try OrthographicRaster.tile(.init(faces: [face(0, 1, material)], limitations: []), materials: materials, projection: .north, side: 1)
            XCTAssertEqual(image.pixels, [0, 255, 0, alpha])
        }
        let faces = [face(0, 0.5, blend), face(0.5, 1, cutout)]
        let first = try OrthographicRaster.tile(.init(faces: faces, limitations: []), materials: materials, projection: .north, side: 2)
        let reversed = try OrthographicRaster.tile(.init(faces: Array(faces.reversed()), limitations: []), materials: materials, projection: .north, side: 2)
        XCTAssertEqual(first.pixels, reversed.pixels)
        XCTAssertEqual(stride(from: 3, to: first.pixels.count, by: 4).map { first.pixels[$0] }.sorted(), [64, 64, 255, 255])
    }

    private func face(_ lower: Float, _ upper: Float, _ material: SurfaceMaterial) -> SurfaceFace {
        SurfaceFace(
            points: [SIMD3(lower, 0, 0), SIMD3(upper, 0, 0), SIMD3(upper, 1, 0), SIMD3(lower, 1, 0)],
            uv: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)], texture: 0, color: SIMD4(repeating: 1), material: material)
    }
}
