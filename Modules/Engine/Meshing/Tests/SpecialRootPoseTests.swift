import Assets
import Formats
import Foundation
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Meshing

final class SpecialRootPoseTests: XCTestCase {
    private struct Capture: Decodable {
        struct Sample: Decodable {
            let profile: String
            let root: [Float]
            let head: [Float]
        }
        let version: String
        let clientSHA256: String
        let profiles: [String: NativeSpecialRootProfile]
        let samples: [Sample]
        private enum CodingKeys: String, CodingKey {
            case version, profiles, samples
            case clientSHA256 = "client_sha256"
        }
    }

    func testNamedCamelAndAttachedShulkerRootsAndDrawnHeadsMatchNativeMatrices() throws {
        let capture = try capture()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 720)
        XCTAssertEqual(capture.samples.count, 720)
        var maximumError: Float = 0
        for sample in capture.samples {
            let profile = try XCTUnwrap(capture.profiles[sample.profile])
            let entity = profile.entity
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            XCTAssertEqual(appearance.bodyYaw, profile.bodyYaw, accuracy: 0.0001, sample.profile)
            let actualRoot = appearance.placement(yaw: appearance.bodyYaw).matrix(appearance.modelTransform(entity))
            let actualHead = try headMatrix(entity, models: models, idle: true)
            let reflection = simd_float4x4(diagonal: SIMD4<Float>(profile.kind == "camel" ? -1 : 1, 1, profile.kind == "camel" ? -1 : 1, 1))
            for (actual, values) in [(actualRoot, sample.root), (actualHead, sample.head)] {
                let expected = try reflection * matrix(values)
                var error: Float = 0
                for column in 0..<4 { for row in 0..<4 { error = max(error, abs(actual[column][row] - expected[column][row])) } }
                maximumError = max(maximumError, error)
                XCTAssertLessThan(
                    error, 0.00002,
                    "\(sample.profile): \(profile.kind),state=\(profile.state),baby=\(profile.baby),named=\(profile.inverted),\(profile.vehicle)")
            }
            let bounds = try XCTUnwrap(EntityBounds.box(entity))
            XCTAssertEqual(Float(bounds.upper.x - bounds.lower.x), profile.width, accuracy: 0.000001)
            XCTAssertEqual(Float(bounds.upper.y - bounds.lower.y), profile.height, accuracy: 0.000001)
            XCTAssertEqual(try XCTUnwrap(EntityBounds.standingEyeHeight(entity)), profile.standingEyeHeight, accuracy: 0.000001)
        }
        print("STRUCTURA_SPECIAL_ROOTS=profiles=720,matrices=1440,maximum_world_matrix_error=\(maximumError)")
    }

    func testLookAimsAtNativeShulkerHeadRaysForEveryAttachmentNameAndVehicle() throws {
        let capture = try capture()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let start = ContinuousClock.now
        var checked = 0
        for sample in capture.samples {
            let profile = try XCTUnwrap(capture.profiles[sample.profile])
            guard profile.kind == "shulker" else { continue }
            let native = try matrix(sample.head)
            let origin = SIMD3<Double>(SIMD3(native.columns.3.x, native.columns.3.y, native.columns.3.z))
            let vector = native * SIMD4<Float>(0, 0, -1, 0)
            let target = origin + simd_normalize(SIMD3<Double>(SIMD3(vector.x, vector.y, vector.z))) * 4
            let source = rotated(profile.entity, yaw: -61, pitch: 12)
            let look = try XCTUnwrap(EntityHeadPose.aim(source, models: models, to: target), sample.profile)
            let aimed = rotated(source, yaw: look.x, pitch: look.y)
            try assertAims(aimed, models: models, target: target, name: sample.profile)
            XCTAssertEqual(aimed.data["Foreign"], profile.entity.data["Foreign"])
            XCTAssertEqual(aimed.vehicle, source.vehicle)
            checked += 1
        }
        XCTAssertEqual(checked, 648)
        print("STRUCTURA_SPECIAL_LOOK=native_rays=\(checked),elapsed=\(start.duration(to: .now))")
    }

    func testPassengerLookHandlesBodyYawBoundariesAndUnreachableTargets() throws {
        let capture = try capture()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let profiles = capture.profiles.values.filter { $0.kind == "shulker" && $0.gallery }
        XCTAssertEqual(profiles.count, 12)
        for profile in profiles {
            let source = rotated(profile.entity, yaw: -61, pitch: 12)
            for difference in [-180.0, -85, -50.001, -50, -49.999, 49.999, 50, 50.001, 85, 179.999] {
                for pitch in [-90.0, 35, 90] {
                    let desired = rotated(source, yaw: Double(profile.vehicleYaw) + difference, pitch: pitch)
                    let ray = try headMatrix(desired, models: models)
                    let origin = SIMD3<Double>(SIMD3(ray.columns.3.x, ray.columns.3.y, ray.columns.3.z))
                    let forward = ray * SIMD4<Float>(0, 0, -1, 0)
                    let target = origin + simd_normalize(SIMD3<Double>(SIMD3(forward.x, forward.y, forward.z))) * 4
                    let look = try XCTUnwrap(EntityHeadPose.aim(source, models: models, to: target), "\(profile.state),\(profile.inverted),\(difference)")
                    try assertAims(rotated(source, yaw: look.x, pitch: look.y), models: models, target: target, name: "\(difference)")
                }
            }
        }
        let profile = try XCTUnwrap(profiles.first { $0.state == 1 && !$0.inverted })
        let source = rotated(profile.entity, yaw: 0, pitch: 0)
        let origin = try XCTUnwrap(EntityHeadPose.read(source, models: models).origin)
        XCTAssertNil(EntityHeadPose.aim(source, models: models, to: origin))
        XCTAssertNil(EntityHeadPose.aim(source, models: models, to: origin + SIMD3(0, 0, 4)))
        XCTAssertNil(EntityHeadPose.aim(source, models: models, to: SIMD3(.infinity, 0, 0)))
    }

    func testSpecialRootsShareWorldPreviewPickingHeadPivotAndLabelsWithoutChangingNBT() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let profiles = try capture().profiles.values.filter(\.gallery)
        XCTAssertEqual(profiles.count, 20)
        for profile in profiles {
            let entity = profile.entity
            let encoded = try NBTWriter.encode(entity.data)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, animate: true)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            let visible = packet.objects.filter { $0.motionIndex == 0 || packet.motions[Int($0.motionIndex) - 1].visibleAtRest }
            XCTAssertEqual(visible.count, mesh.faces.count)
            for (object, face) in zip(visible, mesh.faces) {
                for (a, b) in zip(object.points, face.points) { XCTAssertLessThan(simd_length(SIMD3(a.x, a.y, a.z) - b), 0.00001) }
            }
            let preview = try EntityPreview.build(before: entity, after: entity, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
            XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) })
            XCTAssertEqual(preview.shape?.faces, shape.faces)
            XCTAssertEqual(preview.geometry.replacedEntities, [try EntityTree.renderKey(entity)])
            let face = try XCTUnwrap(shape.faces.first)
            let center = face.reduce(SIMD3<Float>.zero, +) / Float(face.count)
            let normal = simd_normalize(simd_cross(face[1] - face[0], face[2] - face[0]))
            XCTAssertNotNil(shape.intersection(origin: SIMD3<Double>(center + normal * 4), direction: SIMD3<Double>(-normal)))
            let label = try XCTUnwrap(shape.labelAnchor)
            XCTAssertEqual(label.position(at: 0, clip: .still), preview.shape?.labelAnchor?.position(at: 0, clip: .still))
            let head = try headMatrix(entity, models: models)
            let expected = SIMD3<Double>(SIMD3(head.columns.3.x, head.columns.3.y, head.columns.3.z))
            let actual = try XCTUnwrap(EntityHeadPose.read(entity, models: models).origin)
            XCTAssertLessThan(simd_distance(actual, expected), 0.000001)
            XCTAssertEqual(try NBTWriter.encode(entity.data), encoded)
            XCTAssertEqual(entity.data["UUID"], .ints([1, 2, 3, 4]))
            XCTAssertEqual(entity.data["Empty"], .list(type: 4, []))
        }
    }

    private func headMatrix(_ entity: WorldEntity, models: ObjectModels, idle: Bool = false) throws -> simd_float4x4 {
        let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
        let root = try XCTUnwrap(models.parts[appearance.layer + (appearance.exactBaby ? "_BABY" : "")])
        let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: entity.data, riding: appearance.riding, headYaw: appearance.headYaw))
        var local = anchor
        if idle, EntityAnimationClips.available(entity, models: models).contains(.idle),
            let motion = ArticulatedModel.motion(
                root, name: "head", data: entity.data, animations: models.animations[entity.id.minecraftPath] ?? [:], riding: appearance.riding,
                headYaw: appearance.headYaw)
        {
            local = EntityMotion.sample(motion, at: 0, clip: .idle).matrix * local
        }
        return appearance.placement(yaw: appearance.bodyYaw).matrix(appearance.modelTransform(entity)) * local
    }

    private func rotated(_ entity: WorldEntity, yaw: Double, pitch: Double) -> WorldEntity {
        WorldEntity(
            id: entity.id, position: entity.position, yaw: Float(yaw), data: EntityTransform.rotation(entity.data, yaw: yaw, pitch: pitch),
            vehicle: entity.vehicle)
    }

    private func assertAims(_ entity: WorldEntity, models: ObjectModels, target: SIMD3<Double>, name: String) throws {
        let head = try headMatrix(entity, models: models)
        let origin = SIMD3<Double>(SIMD3(head.columns.3.x, head.columns.3.y, head.columns.3.z))
        let vector = head * SIMD4<Float>(0, 0, -1, 0)
        let forward = simd_normalize(SIMD3<Double>(SIMD3(vector.x, vector.y, vector.z)))
        XCTAssertGreaterThan(simd_dot(forward, simd_normalize(target - origin)), 1 - 0.00000001, name)
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count, 16)
        return simd_float4x4(
            SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
            SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15]))
    }

    private func capture() throws -> Capture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeSpecialRoots", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Capture.self, from: Data(contentsOf: url))
    }
}
