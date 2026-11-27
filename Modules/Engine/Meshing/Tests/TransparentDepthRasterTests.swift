import Assets
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class TransparentDepthRasterTests: XCTestCase {
    func testWetSlabsKeepTheVisibleStoneOnEverySideAndStillShowOpenWater() throws {
        let materials = try WaterloggedDepthFixture.materials()
        for type in ["bottom", "top"] {
            let dry = try mesh(type, wet: false, materials: materials)
            let wet = try mesh(type, wet: true, materials: materials)
            for projection in [OrthographicProjection.north, .south, .east, .west] {
                let a = try OrthographicRaster.tile(dry, materials: materials, projection: projection, side: 16)
                let b = try OrthographicRaster.tile(wet, materials: materials, projection: projection, side: 16)
                let stone = stride(from: 0, to: a.pixels.count, by: 4).filter { a.pixels[$0 + 3] == 255 }
                XCTAssertEqual(stone.count, 128, "\(type), \(projection)")
                for offset in stone {
                    XCTAssertEqual(Array(a.pixels[offset..<offset + 4]), Array(b.pixels[offset..<offset + 4]), "Water repainted stone: \(type), \(projection)")
                }
                XCTAssertTrue(stride(from: 0, to: b.pixels.count, by: 4).contains { a.pixels[$0 + 3] == 0 && b.pixels[$0 + 2] > 0 && b.pixels[$0 + 3] > 0 })
            }
        }
    }

    func testPlainBlendRespectsSolidDepthWhileRemainingTransparentLayersDoNotWriteDepth() throws {
        let materials = colors()
        let solid = face(0, depth: 1, alpha: .opaque)
        let reference = try image([solid], materials)
        for depth: Float in [1, 1.01] {
            let water = face(1, depth: depth, alpha: .blend)
            for faces in [[solid, water], [water, solid]] { XCTAssertEqual(try image(faces, materials), reference) }
        }
        XCTAssertNotEqual(try image([solid, face(1, depth: 0.99, alpha: .blend)], materials), reference)
        let single = try image([face(1, depth: 1, alpha: .blend)], materials)
        let double = try image([face(1, depth: 1, alpha: .blend), face(1, depth: 1, alpha: .blend)], materials)
        XCTAssertGreaterThan(double[3], single[3])
    }

    func testExplicitOverlaysAndLayersKeepTheirIntentionalCoplanarColor() throws {
        let materials = colors()
        let solid = face(0, depth: 1, alpha: .opaque)
        let reference = try image([solid], materials)
        for alpha in [SurfaceMaterial.Alpha.cutout, .blend] {
            for layer in [false, true] {
                var overlay = face(1, depth: 1, alpha: alpha)
                if layer { overlay.layer = 1 } else { overlay.overlay = true }
                XCTAssertNotEqual(try image([solid, overlay], materials), reference)
            }
        }
    }

    private func mesh(_ type: String, wet: Bool, materials: MaterialLibrary) throws -> SurfaceMesh {
        let column = try WaterloggedDepthFixture.column(type: type, wet: wet)
        let packet = TerrainMesher.build(column, neighbors: [:], materials: materials, merge: false)
        let point = WaterloggedDepthFixture.point
        let faces = try (packet.opaque + packet.overlays + packet.translucent).map {
            try SurfaceMesh.unpack($0, offset: -SIMD3<Float>(point.vector), models: materials.models?.quads ?? [])
        }
        return SurfaceMesh(faces: faces, limitations: [])
    }

    private func colors() -> MaterialLibrary {
        MaterialLibrary(
            textures: [
                .init(name: "solid", rgba: Array(repeating: [255, 0, 0, 255] as [UInt8], count: 256).flatMap { $0 }),
                .init(name: "water", rgba: Array(repeating: [0, 0, 255, 128] as [UInt8], count: 256).flatMap { $0 }),
            ], layers: [:])
    }

    private func face(_ texture: Int, depth: Float, alpha: SurfaceMaterial.Alpha) -> SurfaceFace {
        SurfaceFace(
            points: [.init(0, 0, depth), .init(1, 0, depth), .init(1, 1, depth), .init(0, 1, depth)],
            uv: [.init(0, 1), .init(1, 1), .init(1, 0), .init(0, 0)], texture: texture, color: .init(repeating: 1), material: .init(alpha: alpha))
    }

    private func image(_ faces: [SurfaceFace], _ materials: MaterialLibrary) throws -> [UInt8] {
        try OrthographicRaster.raster(.init(faces: faces, limitations: []), materials: materials, width: 8, height: 8) { SIMD3($0.x * 8, $0.y * 8, $0.z) }
            .pixels
    }
}
