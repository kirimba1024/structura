import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class EntityObjectGeometryTests: XCTestCase {
    private func entity(_ kind: String, word: Int32 = 4) -> WorldEntity {
        let data: NBT = .compound([
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, word]), "Age": .short(12),
            "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Rotation": .list(type: 5, [.float(47), .float(-18)]),
            "Item": .compound(["id": .string("minecraft:snowball"), "count": .int(1)]),
        ])
        return WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 47, data: data)
    }

    func testSpritesFaceAllSixCameraDirections() throws {
        let materials = try TestResources.java1211Materials()
        for kind in ["experience_orb", "dragon_fireball", "fishing_bobber", "snowball"] {
            let saved = entity(kind)
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let face = try XCTUnwrap(mesh.faces.first)
            let billboard = try XCTUnwrap(face.billboard)
            for forward: SIMD3<Float> in [.init(1, 0, 0), .init(-1, 0, 0), .init(0, 1, 0), .init(0, -1, 0), .init(0, 0, 1), .init(0, 0, -1)] {
                let matrix = billboard.transform(toward: forward)
                let points = face.points.map(matrix.point)
                let normal = simd_normalize(simd_cross(points[1] - points[0], points[2] - points[0]))
                XCTAssertEqual(abs(simd_dot(normal, forward)), 1, accuracy: 0.0001, kind)
            }
            XCTAssertEqual(saved.data, entity(kind).data)
        }
    }

    func testDroppedItemKeepsItsGroundPoseForTheSameSavedData() throws {
        let materials = try TestResources.java1211Materials()
        let saved = entity("item")
        let original = saved.data
        let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
        XCTAssertFalse(mesh.faces.isEmpty)
        XCTAssertTrue(mesh.faces.allSatisfy { $0.billboard == nil })
        let repeated = try SurfaceMesh.build(entity: saved, materials: materials)
        XCTAssertEqual(mesh.faces.map { Array($0.points) }, repeated.faces.map { Array($0.points) })
        let other = try SurfaceMesh.build(entity: entity("item", word: 5), materials: materials)
        XCTAssertNotEqual(mesh.faces.map { Array($0.points) }, other.faces.map { Array($0.points) })
        XCTAssertEqual(saved.data, original)
    }

    func testCrystalKeepsItsNativeBaseAndShellGeometry() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let root = try XCTUnwrap(models.parts["END_CRYSTAL"])
        let saved = entity("end_crystal")
        let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
        let expected = try XCTUnwrap(EndCrystalModel.geometry(root, data: saved.data))
        XCTAssertEqual(mesh.faces.count, expected.count)
        for (face, vertices) in zip(mesh.faces, expected) {
            for (point, vertex) in zip(face.points, vertices) {
                XCTAssertLessThan(simd_distance(point, SIMD3(vertex[0], vertex[1], vertex[2])), 0.00001)
            }
        }
        XCTAssertTrue(mesh.faces.allSatisfy { $0.billboard == nil })
    }
}
