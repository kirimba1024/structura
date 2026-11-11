import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

final class EntityHeadPoseTests: XCTestCase {
    private struct Catalog: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha256 = "client_sha256"
            case entities
        }

        struct Entry: Decodable {
            private enum CodingKeys: String, CodingKey {
                case id
                case headPitch = "head_pitch"
            }

            let id: String
            let headPitch: Bool
        }
        let version: String
        let clientSha256: String
        let entities: [Entry]
    }
    private struct NamedMatrices: Decodable { let matrices: [String: [Float]] }
    private struct ShulkerMatrices: Decodable {
        struct Part: Decodable {
            let transform: [Float]
            let children: [String: Part]
        }
        let placements: [String: [Float]]
        let headPoses: [String: Part]
        let headYaws: [String: Part]
    }

    func testEveryNativeCatalogEntryHasATruthfulHeadControlAndEnabledPitchChangesItsMesh() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeHeadPitchCatalog", withExtension: "json", subdirectory: "Fixtures"))
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        XCTAssertEqual(catalog.version, "1.21.1")
        XCTAssertEqual(catalog.clientSha256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(Set(catalog.entities.map(\.id)), Set(models.creatures.keys.map { "minecraft:" + $0 }))
        XCTAssertEqual(catalog.entities.count, 84)
        var enabled = 0
        for entry in catalog.entities {
            let original = try entity(entry.id)
            let capability = EntityHeadPose.read(original, models: models)
            XCTAssertEqual(capability.range != nil, entry.headPitch, entry.id)
            guard let range = capability.range else {
                XCTAssertNil(capability.origin)
                if capability == .unavailable(.nativeAnimation) {
                    let model = try XCTUnwrap(models.creatures[String(entry.id.dropFirst(10))])
                    let root = try XCTUnwrap(models.parts[model.layer])
                    let expected = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: original.data))
                    for pitch in [-35.0, 80] {
                        let saved = try entity(entry.id, pitch: pitch)
                        let actual = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: saved.data))
                        for column in 0..<4 { XCTAssertEqual(actual[column], expected[column], entry.id) }
                        XCTAssertEqual(saved.data["Rotation"]?.items.last?.number, pitch)
                    }
                }
                continue
            }
            enabled += 1
            XCTAssertNotNil(capability.origin)
            XCTAssertTrue(range.contains(0), entry.id)
            let changed = try entity(entry.id, pitch: min(20, range.upperBound))
            let before = try SurfaceMesh.build(entity: original, materials: materials)
            let after = try SurfaceMesh.build(entity: changed, materials: materials)
            XCTAssertEqual(before.faces.count, after.faces.count, entry.id)
            let first = before.faces.flatMap { Array($0.points) }
            let second = after.faces.flatMap { Array($0.points) }
            XCTAssertTrue(zip(first, second).contains { simd_length($0.0 - $0.1) > 0.00001 }, entry.id)
        }
        XCTAssertEqual(enabled, 60)
        for id in ["example:cow", "minecraft:unknown_creature", "minecraft:item"] {
            XCTAssertNil(EntityHeadPose.read(try entity(id), models: models).range, id)
        }
        XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:cow"), models: nil), .unavailable(.model))
    }

    func testSavedPosesAndNativeLimitsAlsoAccountForUpsideDownNames() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for fields: [String: NBT] in [["Sleeping": .byte(1)], ["Crouching": .byte(1)]] {
            XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:fox", fields: fields), models: models), .unavailable(.savedPose))
        }
        for state in ["scared", "unrolling"] {
            XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:armadillo", fields: ["state": .string(state)]), models: models), .unavailable(.savedPose))
        }
        for state in ["idle", "rolling"] {
            XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:armadillo", fields: ["state": .string(state)]), models: models).range, -22.5...25)
        }
        for sitting in [false, true] {
            let fields: [String: NBT] = ["LastPoseTick": .long(sitting ? -10 : 10)]
            XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:camel", fields: fields), models: models).range, -25...45)
            XCTAssertEqual(
                EntityHeadPose.read(
                    try entity("minecraft:camel", fields: fields.merging(["CustomName": .string("Dinnerbone")]) { _, new in new }), models: models
                ).range, -25...45)
        }
        XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:armadillo", fields: ["CustomName": .string("Grumm")]), models: models).range, -25...22.5)
        XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:ender_dragon"), models: models), .unavailable(.flightHistory))
        XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:dolphin"), models: models), .unavailable(.bodyPitch))
        XCTAssertEqual(EntityHeadPose.read(try entity("minecraft:wither"), models: models), .unavailable(.multipleHeads))
    }

    func testHeadHandlePivotMatchesNativeNamedAndShulkerRendererMatrices() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let named: NamedMatrices = try reference("NativeNamedPose")
        let attachments: ShulkerMatrices = try reference("NativeShulkerPoses")
        for yaw in [0, 90, 237] {
            let cow = try entity("minecraft:cow", yaw: Double(yaw), fields: ["CustomName": .string("Dinnerbone")])
            let head = try XCTUnwrap(models.parts["COW"]?.children["head"])
            let p = try matrix(XCTUnwrap(named.matrices["0-\(yaw)"])) * SIMD4(head.transform[0], head.transform[1], head.transform[2], 1)
            let actual = try XCTUnwrap(EntityHeadPose.read(cow, models: models).origin)
            let expected = cow.position + SIMD3<Double>(-Double(p.x), Double(p.y), -Double(p.z))
            for axis in 0..<3 { XCTAssertEqual(actual[axis], expected[axis], accuracy: 0.00002) }
        }
        let head = try XCTUnwrap(models.parts["SHULKER"]?.children["head"])
        for face in 0..<6 {
            for yaw in [0, 90, 237] {
                let saved = try entity("minecraft:shulker", yaw: Double(yaw), fields: ["AttachFace": .byte(Int8(face)), "Peek": .byte(65)])
                let p = try matrix(XCTUnwrap(attachments.placements["\(face)-\(yaw)"])) * SIMD4(head.transform[0], head.transform[1], head.transform[2], 1)
                let actual = try XCTUnwrap(EntityHeadPose.read(saved, models: models).origin)
                let expected = saved.position + SIMD3<Double>(Double(p.x), Double(p.y), Double(p.z))
                for axis in 0..<3 { XCTAssertEqual(actual[axis], expected[axis], accuracy: 0.00002, "\(face),\(yaw)") }
            }
        }
    }

    func testMountedLookAimsAtNativeHeadRaysForEveryAttachmentAndYaw() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let native: ShulkerMatrices = try reference("NativeShulkerPoses")
        for face in 0..<6 {
            for yaw in [0, 90, 237] {
                for pitch in [-35, 0, 80] {
                    let source = try entity("minecraft:shulker", pitch: 12, yaw: -61, fields: ["AttachFace": .byte(Int8(face)), "Peek": .byte(65)])
                    var head = try XCTUnwrap(native.headPoses[String(pitch)]?.children["head"]?.transform)
                    head[4] = try XCTUnwrap(native.headYaws[String(yaw)]?.children["head"]?.transform[4])
                    let placement = try matrix(XCTUnwrap(native.placements["\(face)-\(yaw)"]))
                    let rotation =
                        simd_float4x4(simd_quatf(angle: head[4], axis: SIMD3(0, 1, 0))) * simd_float4x4(simd_quatf(angle: head[3], axis: SIMD3(1, 0, 0)))
                    let p = placement * SIMD4(head[0], head[1], head[2], 1)
                    let v = placement * rotation * SIMD4<Float>(0, 0, -1, 0)
                    let origin = source.position + SIMD3<Double>(SIMD3(p.x, p.y, p.z))
                    let direction = simd_normalize(SIMD3<Double>(SIMD3(v.x, v.y, v.z)))
                    let target = origin + direction * 3.25
                    let angles = try XCTUnwrap(EntityHeadPose.aim(source, models: models, to: target), "\(face),\(yaw),\(pitch)")
                    var pose = EntityPose(source)
                    pose.yaw = angles.x
                    pose.pitch = angles.y
                    let changed = try EntityTransform.applying(pose, to: source)
                    try assertAims(changed, models: models, at: target)
                    XCTAssertEqual(changed.data["AttachFace"], source.data["AttachFace"])
                    XCTAssertEqual(changed.data["Foreign"], source.data["Foreign"])
                }
            }
        }
    }

    func testNamedMountedLookKeepsSavedDataAndRejectsATargetAtTheHead() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for face in 0..<6 {
            for name in ["Dinnerbone", "Grumm"] {
                let fields: [String: NBT] = ["AttachFace": .byte(Int8(face)), "Peek": .byte(65), "CustomName": .string(name)]
                let desired = try entity("minecraft:shulker", pitch: -35, yaw: 137, fields: fields)
                let (origin, forward) = try headRay(desired, models: models)
                let target = origin + forward * 4
                let source = try entity("minecraft:shulker", pitch: 12, yaw: -61, fields: fields)
                let before = source.data
                let angles = try XCTUnwrap(EntityHeadPose.aim(source, models: models, to: target))
                var pose = EntityPose(source)
                pose.yaw = angles.x
                pose.pitch = angles.y
                try assertAims(EntityTransform.applying(pose, to: source), models: models, at: target)
                XCTAssertEqual(source.data, before)
            }
        }
        let source = try entity("minecraft:shulker", fields: ["AttachFace": .byte(2), "Peek": .byte(65)])
        let origin = try XCTUnwrap(EntityHeadPose.read(source, models: models).origin)
        XCTAssertNil(EntityHeadPose.aim(source, models: models, to: origin))
    }

    func testDyingNamedLookKeepsTheNativeInvertedPitch() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let plain = try entity("minecraft:cow", pitch: 12, yaw: -61, fields: ["DeathTime": .short(5)])
        let named = try entity("minecraft:cow", pitch: 12, yaw: -61, fields: ["DeathTime": .short(5), "CustomName": .string("Dinnerbone")])
        let origin = try XCTUnwrap(EntityHeadPose.read(plain, models: models).origin)
        XCTAssertEqual(EntityHeadPose.read(named, models: models).origin, origin)
        for offset in [SIMD3<Double>(2, -1.5, 3), SIMD3(-3, 1, 0.5)] {
            let expected = try XCTUnwrap(EntityHeadPose.aim(plain, models: models, to: origin + offset))
            XCTAssertEqual(EntityHeadPose.aim(named, models: models, to: origin + offset), SIMD2(expected.x, -expected.y))
        }
        XCTAssertEqual(
            EntityHeadPose.read(try entity("minecraft:armadillo", fields: ["CustomName": .string("Grumm"), "DeathTime": .short(5)]), models: models).range,
            -25...22.5)
    }

    func testMountedLookHandlesTargetsDirectlyAboveAndBelowTheBody() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for face in 0..<6 {
            for name in ["Normal", "Dinnerbone"] {
                let source = try entity("minecraft:shulker", fields: ["AttachFace": .byte(Int8(face)), "Peek": .byte(65), "CustomName": .string(name)])
                for sign in [-1.0, 1] {
                    let target = source.position + SIMD3(0, sign * 4, 0)
                    let angles = EntityHeadPose.aim(source, models: models, to: target)
                    var pose = EntityPose(source)
                    let aimed = try XCTUnwrap(angles, "\(face),\(name),\(sign)")
                    pose.yaw = aimed.x
                    pose.pitch = aimed.y
                    try assertAims(EntityTransform.applying(pose, to: source), models: models, at: target)
                }
            }
        }
    }

    private func headRay(_ entity: WorldEntity, models: ObjectModels) throws -> (SIMD3<Double>, SIMD3<Double>) {
        let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
        let root = try XCTUnwrap(models.parts[appearance.layer])
        let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: entity.data))
        let transform = (appearance.modelTransform(entity) ?? matrix_identity_float4x4) * anchor
        let coordinates = appearance.placement(yaw: entity.yaw)
        let p = transform * SIMD4<Float>(0, 0, 0, 1)
        let v = transform * SIMD4<Float>(0, 0, -1, 0)
        return (
            entity.position + SIMD3<Double>(coordinates.point(SIMD3(p.x, p.y, p.z))),
            simd_normalize(SIMD3<Double>(coordinates.point(SIMD3(v.x, v.y, v.z)) - coordinates.point(.zero)))
        )
    }

    private func assertAims(_ entity: WorldEntity, models: ObjectModels, at target: SIMD3<Double>) throws {
        let (origin, forward) = try headRay(entity, models: models)
        XCTAssertGreaterThan(simd_dot(forward, simd_normalize(target - origin)), 1 - 1e-8)
    }

    private func entity(_ id: String, pitch: Double = 0, yaw: Double = 0, fields: [String: NBT] = [:]) throws -> WorldEntity {
        let data: NBT = .compound(
            fields.merging([
                "id": .string(id), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                "Rotation": .list(type: 6, [.double(yaw), .double(pitch)]), "Foreign": .long(9_007_199_254_740_993),
            ]) { old, _ in old })
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
    }

    private func reference<T: Decodable>(_ name: String) throws -> T {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        guard values.count == 16 else { throw WorldError.invalid("A native matrix must contain 16 values") }
        return simd_float4x4(
            columns: (
                SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
                SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15])
            ))
    }
}
