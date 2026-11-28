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
            let ticks: Int
            let partial: Float
            let icon: Int
            let vertices: [Vertex]
        }
        let version: String
        let samples: [Sample]
    }

    func testQuadIconAndAnimatedColorMatchAllNativeExperienceOrbSamples() throws {
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "NativeExperienceOrb", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: fixture))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.samples.count, 360)
        let library = try XCTUnwrap(TestResources.java1211Materials().objects)
        let selected = entity(.short(1))
        let motion = try XCTUnwrap(EntityObjectMotion.billboard(selected))
        for sample in native.samples {
            let saved = entity(.short(sample.value)).data
            let quad = try XCTUnwrap(ExperienceOrbModel.quad(saved, atlas: library.atlas))
            XCTAssertEqual(ExperienceOrbModel.icon(saved), sample.icon)
            let expectedTint = sample.vertices[0].rgba
            let tint = expectedTint[0] | expectedTint[1] << 8 | expectedTint[2] << 16 | expectedTint[3] << 24
            let seconds = Double(Float(sample.ticks) + sample.partial) / 20
            XCTAssertEqual(EntityMotion.color(motion, at: seconds), tint, "\(sample.value), \(sample.ticks)+\(sample.partial)")
            for (point, expected) in zip(quad.points, sample.vertices) {
                for axis in 0..<3 { XCTAssertEqual(point[axis], expected.point[axis], accuracy: 0.000001) }
            }
            let actualUV = [quad.geometry.uv0, quad.geometry.uv1, quad.geometry.uv2, quad.geometry.uv3]
            for (uv, expected) in zip(actualUV, sample.vertices) {
                XCTAssertEqual(uv, library.atlas.uv(SIMD2(expected.uv[0], expected.uv[1]), texture: "entity/experience_orb", normalized: true))
            }
            XCTAssertEqual(quad.surface.alpha, .blend)
            XCTAssertFalse(quad.surface.shaded)
            XCTAssertFalse(quad.surface.usesHurtOverlay)
        }
        XCTAssertEqual(EntityAnimationClips.available(selected, models: library), [.still, .idle])
        XCTAssertEqual(EntityAnimationClips.duration(.idle, entity: selected, models: library), 4 * .pi / 20)
    }

    func testStillAndInvalidTimesKeepTheNativeRestColorAndValueUsesNativeShort() throws {
        let materials = try TestResources.java1211Materials()
        let values: [(NBT, Int)] = [(.long(65539), 1), (.float(7.9), 2), (.int(-1), 0), (.string("7"), 0)]
        for (value, icon) in values {
            let saved = entity(value)
            let before = saved.data
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let motion = try XCTUnwrap(mesh.faces.first?.motion)
            XCTAssertTrue(motion.hasColorAnimation)
            XCTAssertTrue(motion.hasIdleAnimation)
            XCTAssertEqual(ExperienceOrbModel.icon(saved.data), icon)
            for time in [0, 1, 100, Double.infinity, .nan] {
                XCTAssertEqual(EntityMotion.color(motion, at: time, clip: .still), ExperienceOrbModel.restTint)
            }
            XCTAssertEqual(EntityMotion.color(motion, at: .infinity), ExperienceOrbModel.restTint)
            XCTAssertEqual(EntityMotion.color(motion, at: 9, clipTime: 0.25), EntityMotion.color(motion, at: 0.25))
            XCTAssertEqual(saved.data, before)
        }
    }

    func testBillboardColorRoundTripsAndOldBillboardsRemainWithoutAColorProgram() throws {
        let motion = try XCTUnwrap(EntityObjectMotion.billboard(entity(.short(7))))
        let billboard = try XCTUnwrap(motion.billboard)
        let encoded = try JSONEncoder().encode(billboard)
        XCTAssertEqual(try JSONDecoder().decode(EntityPartMotion.Billboard.self, from: encoded), billboard)
        let old = Data("{\"mode\":\"center\",\"yaw\":47,\"pitch\":-18}".utf8)
        XCTAssertNil(try JSONDecoder().decode(EntityPartMotion.Billboard.self, from: old).color)
        let plain = EntityPartMotion(joints: [], billboard: .init(mode: .center, yaw: 0, pitch: 0))
        XCTAssertNil(EntityMotion.color(plain, at: 1))
        XCTAssertFalse(plain.hasColorAnimation)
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
