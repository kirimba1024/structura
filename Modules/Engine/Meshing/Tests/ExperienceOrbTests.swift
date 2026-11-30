import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest

@testable import Meshing

final class ExperienceOrbTests: XCTestCase {
    private struct Native: Decodable {
        struct Sample: Decodable {
            struct Vertex: Decodable {
                let point: [Float]
                let rgba: [UInt32]
                let uv: [Float]
            }
            let value: Int16
            let icon: Int
            let vertices: [Vertex]
        }
        let version: String
        let samples: [Sample]
    }

    func testQuadIconAndColorMatchNativeExperienceOrbAtRest() throws {
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "NativeExperienceOrb", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: fixture))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.samples.count, 24)
        let library = try XCTUnwrap(TestResources.java1211Materials().objects)
        for sample in native.samples {
            let saved = entity(.short(sample.value)).data
            let quad = try XCTUnwrap(ExperienceOrbModel.quad(saved, atlas: library.atlas))
            XCTAssertEqual(ExperienceOrbModel.icon(saved), sample.icon)
            let expectedTint = sample.vertices[0].rgba
            let tint = expectedTint[0] | expectedTint[1] << 8 | expectedTint[2] << 16 | expectedTint[3] << 24
            XCTAssertEqual(quad.material.x, tint)
            for (point, expected) in zip(quad.points, sample.vertices) {
                for axis in 0..<3 { XCTAssertEqual(point[axis], expected.point[axis], accuracy: 0.000001) }
            }
            let actualUV = [quad.geometry.uv0, quad.geometry.uv1, quad.geometry.uv2, quad.geometry.uv3]
            for (uv, expected) in zip(actualUV, sample.vertices) {
                XCTAssertEqual(uv, library.atlas.uv(SIMD2(expected.uv[0], expected.uv[1]), texture: "entity/experience_orb", normalized: true))
            }
            XCTAssertEqual(quad.surface.alpha, .blend)
            XCTAssertFalse(quad.surface.shaded)
        }
    }

    func testSavedValueUsesNativeShortAndKeepsTheRestColor() throws {
        let materials = try TestResources.java1211Materials()
        let values: [(NBT, Int)] = [(.long(65539), 1), (.float(7.9), 2), (.int(-1), 0), (.string("7"), 0)]
        for (value, icon) in values {
            let saved = entity(value)
            let before = saved.data
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let face = try XCTUnwrap(mesh.faces.first)
            XCTAssertNotNil(face.billboard)
            XCTAssertEqual(ExperienceOrbModel.icon(saved.data), icon)
            XCTAssertEqual(face.baseColor.x, 127.0 / 255)
            XCTAssertEqual(face.baseColor.y, 1)
            XCTAssertEqual(face.baseColor.z, 3.0 / 255)
            XCTAssertEqual(face.baseColor.w, 128.0 / 255)
            XCTAssertEqual(saved.data, before)
        }
    }

    private func entity(_ value: NBT) -> WorldEntity {
        let data = NBT.compound([
            "id": .string("minecraft:experience_orb"), "Value": value, "Age": .short(123), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "Foreign": .long(9_007_199_254_740_993),
        ])
        return WorldEntity(id: "minecraft:experience_orb", position: .zero, yaw: 0, data: data)
    }
}
