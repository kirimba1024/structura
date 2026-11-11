import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class EntityObjectMotionTests: XCTestCase {
    private func entity(_ kind: String, word: Int32 = 4) -> WorldEntity {
        let data: NBT = .compound([
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, word]), "Age": .short(12),
            "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Rotation": .list(type: 5, [.float(47), .float(-18)]),
            "Item": .compound(["id": .string("minecraft:snowball"), "count": .int(1)]),
        ])
        return WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 47, data: data)
    }

    func testSpritesFaceAllSixCameraDirectionsEvenInStillMode() throws {
        let materials = try TestResources.java1211Materials()
        for kind in ["experience_orb", "dragon_fireball", "fishing_bobber", "snowball"] {
            let saved = entity(kind)
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let face = try XCTUnwrap(mesh.faces.first)
            let motion = try XCTUnwrap(face.motion)
            XCTAssertNotNil(motion.billboard)
            for forward: SIMD3<Float> in [.init(1, 0, 0), .init(-1, 0, 0), .init(0, 1, 0), .init(0, -1, 0), .init(0, 0, 1), .init(0, 0, -1)] {
                let matrix = EntityMotion.sample(motion, at: 0, clip: .still, forward: forward)
                let points = face.points.map(matrix.point)
                let normal = simd_normalize(simd_cross(points[1] - points[0], points[2] - points[0]))
                XCTAssertEqual(abs(simd_dot(normal, forward)), 1, accuracy: 0.0001, kind)
                XCTAssertEqual(EntityMotion.sample(motion, at: 10, clip: .still, forward: forward), matrix)
            }
            XCTAssertEqual(saved.data, entity(kind).data)
        }
    }

    func testItemIdleUsesAStableUUIDPhaseAndStillKeepsTheGroundPose() throws {
        let materials = try TestResources.java1211Materials()
        let saved = entity("item")
        let original = saved.data
        let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
        let face = try XCTUnwrap(mesh.faces.first)
        let motion = try XCTUnwrap(face.motion)
        let point = face.points[0]
        XCTAssertEqual(EntityMotion.sample(motion, at: 0, clip: .still), .identity)
        XCTAssertEqual(EntityMotion.sample(motion, at: 100, clip: .still), .identity)
        XCTAssertLessThan(simd_distance(EntityMotion.sample(motion, at: 0).point(point), point), 0.00001)
        let moved = EntityMotion.sample(motion, at: 0.7)
        XCTAssertGreaterThan(simd_distance(moved.point(point), point), 0.01)
        XCTAssertEqual(EntityMotion.sample(EntityObjectMotion.item(saved.data), at: 0.7), EntityMotion.sample(EntityObjectMotion.item(original), at: 0.7))
        XCTAssertNotEqual(EntityObjectMotion.itemRest(saved.data), EntityObjectMotion.itemRest(entity("item", word: 5).data))
        XCTAssertEqual(saved.data, original)
    }

    func testCrystalAnimationTransformsEachShellToItsNativeAgeWithoutMovingTheBase() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let root = try XCTUnwrap(models.parts["END_CRYSTAL"])
        let saved = entity("end_crystal")
        let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
        let expected = try XCTUnwrap(EndCrystalModel.geometry(root, data: saved.data, age: 37))
        XCTAssertEqual(mesh.faces.count, expected.count)
        for (face, vertices) in zip(mesh.faces, expected) {
            let transform = face.motion.map { EntityMotion.sample($0, at: 37.0 / 20) } ?? .identity
            for (point, vertex) in zip(face.points, vertices) {
                XCTAssertLessThan(simd_distance(transform.point(point), SIMD3(vertex[0], vertex[1], vertex[2])), 0.00001)
            }
        }
        XCTAssertTrue(mesh.faces.prefix(6).allSatisfy { $0.motion == nil })
        XCTAssertEqual(EntityAnimationClips.available(saved, models: models), [.still, .idle])
    }
}
