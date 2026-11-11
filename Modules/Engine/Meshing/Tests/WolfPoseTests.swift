import Assets
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class WolfPoseTests: XCTestCase {
    func testTameTextureWinsOverSavedAngerForEveryNativeVariantWithoutChangingNBT() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for variant in ["pale", "woods", "ashen", "black", "chestnut", "rusty", "spotted", "striped", "snowy"] {
            for (tame, anger, suffix) in [(true, 200, "_tame"), (true, 0, "_tame"), (false, 200, "_angry"), (false, 0, "")] {
                var fields: [String: NBT] = [
                    "id": .string("minecraft:wolf"), "UUID": .ints([1, 2, 3, 4]),
                    "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "variant": .string("minecraft:" + variant),
                    "AngerTime": .int(Int32(anger)), "Foreign": .long(9_007_199_254_740_993),
                ]
                if tame { fields["Owner"] = .ints([5, 6, 7, 8]) }
                let data = NBT.compound(fields)
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
                let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
                XCTAssertEqual(appearance.texture, "entity/wolf/wolf" + (variant == "pale" ? "" : "_" + variant) + suffix)
                XCTAssertEqual(entity.data, data)
            }
        }
    }

    func testSittingMatchesNative1211PartTransformsForAdultAndBaby() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let expected: [(String, SIMD3<Float>, Float)] = [
            ("upper_body", SIMD3(-1, 16, -3), 1.2566371),
            ("body", SIMD3(0, 18, 0), 0.7853982),
            ("tail", SIMD3(-1, 21, 6), 0.62831855),
            ("right_hind_leg", SIMD3(-2.5, 22.7, 2), 4.712389),
            ("left_hind_leg", SIMD3(0.5, 22.7, 2), 4.712389),
            ("right_front_leg", SIMD3(-2.49, 17, -4), 5.811947),
            ("left_front_leg", SIMD3(0.51, 17, -4), 5.811947),
        ]
        for age in [0, -24000] {
            let entity = try wolf(sitting: .byte(1), age: age)
            let root = try XCTUnwrap(models.parts[age == 0 ? "WOLF" : "WOLF_BABY"])
            XCTAssertTrue(EntityModelParts.requiresPose(entity.data))
            let scale: Float = age == 0 ? 1 : 0.5
            let offset = SIMD3<Float>(0, age == 0 ? 0 : 12, 0)
            for (name, position, angle) in expected {
                let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: entity.data))
                let columns = [
                    SIMD4(scale, 0, 0, 0), SIMD4(0, cos(angle) * scale, sin(angle) * scale, 0),
                    SIMD4(0, -sin(angle) * scale, cos(angle) * scale, 0), SIMD4(position * scale + offset, 1),
                ]
                for axis in 0..<4 {
                    for component in 0..<4 {
                        XCTAssertEqual(anchor[axis][component], columns[axis][component], accuracy: 0.00001, "\(name), age \(age)")
                    }
                }
            }
        }
    }

    func testMissingFalseAndUnknownSittingKeepTheStandingGeometry() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for age in [0, -24000] {
            let root = try XCTUnwrap(models.parts[age == 0 ? "WOLF" : "WOLF_BABY"])
            let standing = ArticulatedModel.faces(root, data: try wolf(age: age).data)
            for flag: NBT in [.byte(0), .byte(-1), .int(2), .string("true"), .compound([:])] {
                let entity = try wolf(sitting: flag, age: age)
                XCTAssertEqual(ArticulatedModel.faces(root, data: entity.data), standing)
                XCTAssertFalse(EntityModelParts.requiresPose(entity.data))
                XCTAssertEqual(entity.data["Sitting"], flag)
            }
            XCTAssertNotEqual(ArticulatedModel.faces(root, data: try wolf(sitting: .byte(1), age: age).data), standing)
        }
        let root = try XCTUnwrap(models.parts["WOLF"])
        let foreign: NBT = .compound(["id": .string("example:wolf"), "Sitting": .byte(1)])
        XCTAssertEqual(ArticulatedModel.faces(root, data: foreign), ArticulatedModel.faces(root, data: .compound([:])))
    }

    func testHeadAndCollarFollowTheSameSavedPoseWithoutChangingHeadPitch() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for age in [0, -24000] {
            let root = try XCTUnwrap(models.parts[age == 0 ? "WOLF" : "WOLF_BABY"])
            let standing = try wolf(age: age, pitch: 30)
            let sitting = try wolf(sitting: .byte(1), age: age, pitch: 30)
            for part in ["head", "real_head"] {
                let before = try XCTUnwrap(ArticulatedModel.anchor(root, name: part, data: standing.data))
                let after = try XCTUnwrap(ArticulatedModel.anchor(root, name: part, data: sitting.data))
                for axis in 0..<4 { XCTAssertEqual(before[axis], after[axis]) }
                XCTAssertEqual(after.columns.1.y, cos(Float.pi / 6), accuracy: 0.00001)
                XCTAssertEqual(after.columns.1.z, sin(Float.pi / 6), accuracy: 0.00001)
            }
        }
    }

    func testWorldPreviewExportAndPickingUseTheSameSittingGeometryAndKeepNBT() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for age in [0, -24000] {
            for yaw: Float in [-90, 0, 67] {
                for pitch: Float in [0, 25] {
                    let entity = try wolf(sitting: .byte(1), age: age, yaw: yaw, pitch: pitch)
                    let original = entity.data
                    let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
                    let empty = TerrainPacket(
                        address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
                    let world = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column)
                    let animated = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, animate: true)
                    let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
                    let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
                    let preview = try EntityPreview.build(before: entity, after: entity, materials: materials)
                    let points = world.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) } }
                    XCTAssertEqual(points, animated.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) } })
                    XCTAssertEqual(points, mesh.faces.map { Array($0.points) })
                    XCTAssertEqual(points, shape.faces)
                    XCTAssertEqual(points, preview.shape?.faces)
                    XCTAssertEqual(mesh.faces.count, 132)
                    XCTAssertTrue(world.issues.isEmpty)
                    XCTAssertTrue(mesh.limitations.isEmpty)
                    XCTAssertTrue(world.motions.isEmpty)
                    XCTAssertTrue(animated.motions.isEmpty)
                    XCTAssertEqual(preview.geometry.vertices.count, mesh.faces.count * 6)
                    for (index, face) in points.enumerated() {
                        for (corner, vertex) in [0, 1, 2, 0, 2, 3].enumerated() {
                            let point = preview.geometry.vertices[index * 6 + corner].position
                            XCTAssertEqual(SIMD3(point.x, point.y, point.z), face[vertex])
                        }
                    }
                    let standing = try wolf(age: age, yaw: yaw, pitch: pitch)
                    let standingShape = try XCTUnwrap(EntityShape.build(standing, materials: materials))
                    XCTAssertNotEqual(shape.faces, standingShape.faces)
                    let head = try XCTUnwrap(shape.faces.first)
                    let target = head.reduce(SIMD3<Float>.zero, +) / 4
                    let normal = simd_normalize(simd_cross(head[1] - head[0], head[2] - head[0]))
                    let point = SIMD3<Double>(Double(target.x), Double(target.y), Double(target.z))
                    let direction = SIMD3<Double>(Double(normal.x), Double(normal.y), Double(normal.z))
                    XCTAssertNotNil(shape.intersection(origin: point + direction * 2, direction: -direction))
                    XCTAssertEqual(entity.data, original)
                    XCTAssertEqual(entity.data["UUID"], .ints([1, 2, 3, 4]))
                    XCTAssertEqual(entity.data["Foreign"]?["Empty"], .list(type: 4, []))
                }
            }
        }
    }

    private func wolf(sitting: NBT? = nil, age: Int = 0, yaw: Float = 0, pitch: Float = 0) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:wolf"), "UUID": .ints([1, 2, 3, 4]), "Owner": .ints([5, 6, 7, 8]),
            "Age": .int(Int32(age)), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        if let sitting { fields["Sitting"] = sitting }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
