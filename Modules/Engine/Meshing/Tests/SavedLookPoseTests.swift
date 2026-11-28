import Assets
import Formats
import Foundation
import RenderStyle
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class SavedLookPoseTests: XCTestCase {
    private struct Capture: Decodable {
        struct Sample: Decodable {
            let profile: String
            let parts: [String: [Float]]
        }
        let version: String
        let clientSHA256: String
        let profiles: [String: NativeSavedLookProfile]
        let samples: [Sample]
        private enum CodingKeys: String, CodingKey {
            case version, profiles, samples
            case clientSHA256 = "client_sha256"
        }
    }

    private struct StaticPoses: Decodable {
        struct Part: Decodable {
            let transform: [Float]
            let children: [String: Part]
        }
        let poses: [String: Part]
    }

    func testSavedPassengerLookMatchesNativeStateEntryAndDinnerboneInputs() throws {
        let capture = try capture()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 396)
        XCTAssertEqual(capture.samples.count, 396)
        XCTAssertEqual(Set(capture.profiles.values.map(\.kind)).count, 15)
        var maximumAngle = 0.0
        var maximumPosition: Float = 0
        var comparisons = 0
        let staticURL = try XCTUnwrap(Bundle.module.url(forResource: "NativeSavedAnimalPoses", withExtension: "json", subdirectory: "Fixtures"))
        let staticPoses = try JSONDecoder().decode(StaticPoses.self, from: Data(contentsOf: staticURL))
        var flyingBat: [String: [Float]] = [:]
        func collectBat(_ part: StaticPoses.Part, name: String) {
            flyingBat[name] = part.transform
            for (key, child) in part.children { collectBat(child, name: key) }
        }
        collectBat(try XCTUnwrap(staticPoses.poses["bat-flying"]), name: "")
        flyingBat["root"] = flyingBat[""]
        for sample in capture.samples {
            let profile = try XCTUnwrap(capture.profiles[sample.profile])
            let entity = profile.entity
            let data = entity.data
            let encoded = try NBTWriter.encode(data)
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            XCTAssertEqual(appearance.bodyYaw, profile.bodyYaw, accuracy: 0.0001)
            XCTAssertEqual(appearance.headYaw, profile.headYaw, accuracy: 0.0001)
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[profile.kind]).layer])
            func actual(_ path: String) throws -> simd_float4x4 {
                let name = path.split(separator: "/").last.map(String.init) ?? ""
                let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: data, riding: true, headYaw: appearance.headYaw))
                let motion = ArticulatedModel.motion(
                    root, name: name, data: data, animations: models.animations[profile.kind] ?? [:], riding: true, headYaw: appearance.headYaw)
                let clip: EntityAnimationID = EntityAnimationClips.available(entity, models: models).contains(.idle) ? .idle : .still
                return (motion.map { EntityMotion.sample($0, at: 0, clip: clip).matrix } ?? matrix_identity_float4x4) * anchor
            }
            for (path, values) in sample.parts {
                var local = try actual(path)
                if !path.isEmpty { local = try actual(path.split(separator: "/").dropLast().joined(separator: "/")).inverse * local }
                let name = path.split(separator: "/").last.map(String.init) ?? ""
                let staticFlyingBat = profile.kind == "bat" && (data["BatFlags"]?.integer ?? 0) & 1 == 0
                let expected = EntityPartTransform.local(staticFlyingBat ? try XCTUnwrap(flyingBat[name]) : values)
                let delta = rotation(local) * rotation(expected).inverse
                let angle = 2 * atan2(simd_length(delta.imag), abs(delta.real))
                XCTAssertLessThanOrEqual(angle, 0.001, "\(sample.profile)/\(path)")
                maximumAngle = max(maximumAngle, angle)
                for axis in 0..<3 {
                    let error = abs(local.columns.3[axis] - expected.columns.3[axis])
                    XCTAssertLessThanOrEqual(error, 0.003, "\(sample.profile)/\(path)")
                    maximumPosition = max(maximumPosition, error)
                }
                comparisons += 1
            }
            XCTAssertEqual(try NBTWriter.encode(entity.data), encoded)
        }
        print("STRUCTURA_SAVED_LOOK=profiles=396,samples=396,comparisons=\(comparisons),maximum_angle_rad=\(maximumAngle),maximum_position=\(maximumPosition)")
    }

    func testSavedLookUsesTheSameWorldPreviewPickingAndHeadOriginGeometry() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let capture = try capture()
        let names = [
            "horse_0", "camel_1", "armadillo_0", "armadillo_1", "fox_2", "fox_4", "bat_0", "bat_1", "cat_1", "parrot_1", "wolf_1", "shulker_1", "enderman_1",
            "armor_stand_1",
        ]
        for name in names {
            for inverted in [false, true] {
                let profile = try XCTUnwrap(capture.profiles[name + "_baby_false_yaw_120_inverted_\(inverted)"])
                let entity = profile.entity
                let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
                let source = TerrainPacket(
                    address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
                let packet = try ObjectMesher(library: models, materials: materials).attach(to: source, column: column, animate: true)
                let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
                XCTAssertEqual(packet.objects.count, mesh.faces.count + mesh.animationFaces.count, name)
                func visible(_ object: ObjectQuad) -> Bool { object.motionIndex == 0 || packet.motions[Int(object.motionIndex) - 1].visibleAtRest }
                for (objects, faces) in [(packet.objects.filter { visible($0) }, mesh.faces), (packet.objects.filter { !visible($0) }, mesh.animationFaces)] {
                    XCTAssertEqual(objects.count, faces.count, name)
                    for (object, face) in zip(objects, faces) {
                        for (a, b) in zip(object.points, face.points) { XCTAssertLessThan(simd_length(SIMD3(a.x, a.y, a.z) - b), 0.00001, name) }
                    }
                }
                let preview = try EntityPreview.build(before: entity, after: entity, materials: materials)
                let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
                XCTAssertEqual(preview.shape?.faces, shape.faces, name)
                XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) }, name)
                XCTAssertEqual(preview.geometry.replacedEntities, [try EntityTree.renderKey(entity)])
                if EntityHeadPose.read(entity, models: models).range != nil {
                    let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
                    let root = try XCTUnwrap(models.parts[appearance.layer])
                    let head = EntityModelParts.isHorse(entity.data) ? "head_parts" : "head"
                    var pivot = try XCTUnwrap(ArticulatedModel.anchor(root, name: head, data: entity.data, riding: true, headYaw: appearance.headYaw)).columns.3
                    if let transform = appearance.modelTransform(entity) { pivot = transform * pivot }
                    let expected = appearance.placement(yaw: appearance.bodyYaw).point(SIMD3(pivot.x, pivot.y, pivot.z))
                    XCTAssertEqual(EntityHeadPose.read(entity, models: models).origin, SIMD3<Double>(expected), name)
                }
            }
        }
    }

    func testNamedHorseLookKeepsNativePreparePitchWhileOtherNamesUseRendererPitch() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let profiles = try capture().profiles
        for dying in [false, true] {
            for kind in ["horse", "donkey", "mule", "skeleton_horse", "zombie_horse", "cat"] {
                let profile = try XCTUnwrap(profiles[kind + "_0_baby_false_yaw_0_inverted_false"])
                guard case .compound(var fields) = profile.data else { return XCTFail("Expected an entity") }
                if dying { fields["DeathTime"] = .short(5) }
                let plain = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
                fields["CustomName"] = .string("Dinnerbone")
                let named = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
                let origin = try XCTUnwrap(EntityHeadPose.read(named, models: models).origin)
                let target = origin + SIMD3<Double>(0, 1, 4)
                let plainOrigin = try XCTUnwrap(EntityHeadPose.read(plain, models: models).origin)
                let expected = try XCTUnwrap(EntityHeadPose.aim(plain, models: models, to: plainOrigin + SIMD3<Double>(0, 1, 4)))
                let actual = try XCTUnwrap(EntityHeadPose.aim(named, models: models, to: target))
                XCTAssertEqual(actual.y, (kind != "cat") != dying ? -expected.y : expected.y, accuracy: 0.000001, "\(kind), dying \(dying)")
                XCTAssertEqual(named.data["Foreign"], plain.data["Foreign"])
            }
        }
    }

    private func capture() throws -> Capture {
        try JSONDecoder().decode(
            Capture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeSavedLook.json")))
    }
    private func rotation(_ matrix: simd_float4x4) -> simd_quatd {
        func axis(_ vector: SIMD4<Float>) -> SIMD3<Double> { simd_normalize(SIMD3(Double(vector.x), Double(vector.y), Double(vector.z))) }
        return simd_normalize(simd_quatd(simd_double3x3(axis(matrix.columns.0), axis(matrix.columns.1), axis(matrix.columns.2))))
    }
}
