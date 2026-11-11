import Assets
import Meshing
import RenderStyle
import XCTest
import simd

final class SurfaceCornerTests: XCTestCase {
    func testEveryAmbientPatternKeepsItsPhysicalCornersAndOccludedDiagonal() throws {
        for side in 0..<6 {
            let points = ModelGeometry.points(side, lo: .zero, hi: SIMD3(repeating: 1))
            let uv: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
            for packed in 0..<256 {
                let ambient = (0..<4).map { packed >> ($0 * 2) & 3 }
                let start = ambient[0] + ambient[2] < ambient[1] + ambient[3] ? 1 : 0
                for back in [false, true] {
                    let surface = UInt32(side) << RenderTerrainFaceShift | UInt32(packed) << RenderAmbientShift | (back ? RenderTerrainBackFace : 0)
                    let face = try SurfaceMesh.unpack(
                        TerrainQuad(position: RenderPackPosition(0, 0, 0), surface: surface, tint: 0xffffff, shape: 0), offset: .zero, models: [])
                    for vertex in 0..<4 {
                        let corner = (start + (back ? -vertex : vertex) + 4) % 4
                        XCTAssertEqual(face.points[vertex], points[corner])
                        XCTAssertEqual(face.uv[vertex], uv[corner])
                        XCTAssertEqual(try XCTUnwrap(face.ambient)[vertex], 1 - Float(ambient[corner]) * RenderAmbientStep, accuracy: 0.00001)
                    }
                    XCTAssertTrue(face.singleSided)
                }
            }
        }
    }

    func testLegacyWaterIsTwoSidedWhileNativeBlockSurfacesCull() throws {
        for kind: UInt32 in [0, 1, 2, 3, 4, 5, 6, 7] {
            for back in [false, true] {
                let surface = kind << RenderTerrainKindShift | (back ? RenderTerrainBackFace : 0)
                let face = try SurfaceMesh.unpack(
                    TerrainQuad(position: RenderPackPosition(0, 0, 0), surface: surface, tint: 0xffffff, shape: 0), offset: .zero, models: [])
                XCTAssertEqual(face.singleSided, kind != 2)
                let normal = simd_cross(face.points[1] - face.points[0], face.points[2] - face.points[0])
                XCTAssertGreaterThan(simd_dot(normal, SIMD3<Float>(back ? 1 : -1, 0, 0)), 0)
            }
        }
    }

    func testSixOrthographicDirectionsKeepTheirOwnFrontFace() throws {
        let textures = (0..<6).map { side in
            TexturePixels(name: "face\(side)", rgba: Array(repeating: [UInt8(32 + side * 32), 0, 0, 255], count: 256).flatMap { $0 })
        }
        let materials = MaterialLibrary(textures: textures, layers: [:])
        let faces = (0..<6).map { side in
            var face = SurfaceFace(
                points: ModelGeometry.points(side, lo: .zero, hi: SIMD3(repeating: 1)), uv: [SIMD2<Float>](repeating: .zero, count: 4),
                texture: side, color: SIMD4(repeating: 1))
            face.singleSided = true
            return face
        }
        let mesh = SurfaceMesh(faces: faces, limitations: [])
        for projection in OrthographicProjection.allCases {
            let image = try OrthographicRaster.tile(mesh, materials: materials, projection: projection, side: 16)
            XCTAssertEqual(Array(image.pixels[(8 + 8 * 16) * 4..<(8 + 8 * 16) * 4 + 4]), [UInt8(32 + projection.face * 32), 0, 0, 255], projection.rawValue)
        }
    }
}
