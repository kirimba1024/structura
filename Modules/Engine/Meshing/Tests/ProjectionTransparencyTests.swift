import Assets
import Meshing
import XCTest
import simd

final class ProjectionTransparencyTests: XCTestCase {
    func testSharedEdgesBelongToExactlyOneFaceInEitherWindingAndOrder() throws {
        let materials = library([[255, 255, 255, 128]])
        let whole = rectangle(0, 4, 0, 4)
        let layouts = [
            [rectangle(0, 1.5, 0, 4), rectangle(1.5, 4, 0, 4)],
            [rectangle(0, 4, 0, 1.5), rectangle(0, 4, 1.5, 4)],
            [rectangle(0, 1.5, 0, 1.5), rectangle(1.5, 4, 0, 1.5), rectangle(0, 1.5, 1.5, 4), rectangle(1.5, 4, 1.5, 4)],
            [triangle(.init(0, 0, 0), .init(4, 0, 0), .init(0, 4, 0)), triangle(.init(4, 0, 0), .init(4, 4, 0), .init(0, 4, 0))],
        ]
        let expected = Array(repeating: [255, 255, 255, 128] as [UInt8], count: 16).flatMap { $0 }
        for reversedWinding in [false, true] {
            for reversedOrder in [false, true] {
                for layout in [[whole]] + layouts {
                    let faces = layout.map { points in face(reversedWinding ? Array(points.reversed()) : points) }
                    let pixels = try raster(reversedOrder ? Array(faces.reversed()) : faces, materials)
                    XCTAssertEqual(pixels, expected, "winding=\(reversedWinding), order=\(reversedOrder), faces=\(layout.count)")
                }
            }
        }
    }

    func testLinearLightCompositionMatchesKnownSRGBValues() throws {
        let materials = library([[0, 0, 0, 255], [255, 255, 255, 128], [255, 0, 0, 128], [0, 0, 255, 128], [128, 128, 128, 255]])
        let points = rectangle(0, 4, 0, 4)
        let black = face(points, texture: 0, opaque: true, depth: 3)
        let white = face(points, texture: 1, depth: 2)
        XCTAssertEqual(Array(try raster([black, white], materials).prefix(4)), [188, 188, 188, 255])
        let red = face(points, texture: 2, depth: 2)
        let blue = face(points, texture: 3, depth: 1)
        XCTAssertEqual(Array(try raster([black, red, blue], materials).prefix(4)), [137, 0, 188, 255])
        XCTAssertEqual(Array(try raster([red, blue], materials).prefix(4)), [156, 0, 213, 191])
        let tinted = face(points, texture: 4, opaque: true, tint: .init(0.25, 0.5, 1, 1))
        XCTAssertEqual(Array(try raster([tinted], materials).prefix(4)), [66, 92, 128, 255])
    }

    private func library(_ colors: [[UInt8]]) -> MaterialLibrary {
        MaterialLibrary(
            textures: colors.enumerated().map { .init(name: "color-\($0.offset)", rgba: Array(repeating: $0.element, count: 256).flatMap { $0 }) }, layers: [:])
    }

    private func rectangle(_ x0: Float, _ x1: Float, _ y0: Float, _ y1: Float) -> [SIMD3<Float>] {
        [.init(x0, y0, 0), .init(x1, y0, 0), .init(x1, y1, 0), .init(x0, y1, 0)]
    }

    private func triangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> [SIMD3<Float>] { [a, b, c, c] }

    private func face(_ points: [SIMD3<Float>], texture: Int = 0, opaque: Bool = false, depth: Float = 0, tint: SIMD4<Float> = .init(repeating: 1))
        -> SurfaceFace
    {
        SurfaceFace(
            points: points.map { .init($0.x, $0.y, depth) }, uv: Array(repeating: .zero, count: 4), texture: texture, color: tint,
            material: .init(alpha: opaque ? .opaque : .blend))
    }

    private func raster(_ faces: [SurfaceFace], _ materials: MaterialLibrary) throws -> [UInt8] {
        try OrthographicRaster.raster(.init(faces: faces, limitations: []), materials: materials, width: 4, height: 4) { $0 }.pixels
    }
}
