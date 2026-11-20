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

final class DeathPoseTests: XCTestCase {
    private struct Capture: Decodable {
        struct Sample: Decodable {
            let profile: String
            let ticks: Int
            let yaw: Float
            let matrix: [Float]
        }
        struct Numeric: Decodable {
            let type: String
            let value: String
            let ticks: Int
        }
        let version: String
        let clientSHA256: String
        let profiles: [String: NativeDeathRootProfile]
        let samples: [Sample]
        let numericInputs: [Numeric]
        private enum CodingKeys: String, CodingKey {
            case version, profiles, samples
            case clientSHA256 = "client_sha256"
            case numericInputs = "numeric_inputs"
        }
    }

    func testSavedDeathAndItsNameSleepAndPassengerBranchesMatchNativeRendererMatrices() throws {
        let capture = try capture()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 115)
        XCTAssertEqual(Set(capture.profiles.values.map(\.kind)).count, 83)
        XCTAssertEqual(capture.samples.count, 1364)
        var maximum: Float = 0
        for sample in capture.samples {
            let profile = try XCTUnwrap(capture.profiles[sample.profile])
            let entity = profile.entity(yaw: sample.yaw, ticks: sample.ticks)
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            XCTAssertEqual(LivingRootPose.usesSleepingPose(entity.data), profile.sleepingPose)
            let actual = appearance.placement(yaw: appearance.bodyYaw).matrix(appearance.modelTransform(entity, bed: profile.sleeping ? bed : nil))
            let expected = normalized(try matrix(sample.matrix), profile: profile)
            var error: Float = 0
            for column in 0..<4 { for row in 0..<4 { error = max(error, abs(actual[column][row] - expected[column][row])) } }
            maximum = max(maximum, error)
            XCTAssertLessThan(error, 0.00005, "\(sample.profile):\(profile.kind),ticks=\(sample.ticks),yaw=\(sample.yaw)")
            if sample.ticks > 0 { XCTAssertEqual(EntityAnimationClips.available(entity, models: models), [.still]) }
        }
        print("STRUCTURA_DEATH_ROOTS=profiles=115,samples=1364,maximum_world_matrix_error=\(maximum)")
    }

    func testDeathTimeUsesNativeShortConversionsAndPreservesEveryStoredType() throws {
        let capture = try capture()
        XCTAssertEqual(capture.numericInputs.count, 19)
        for sample in capture.numericInputs {
            let value: NBT
            switch sample.type {
            case "byte": value = .byte(try XCTUnwrap(Int8(sample.value)))
            case "short": value = .short(try XCTUnwrap(Int16(sample.value)))
            case "int": value = .int(try XCTUnwrap(Int32(sample.value)))
            case "long": value = .long(try XCTUnwrap(Int64(sample.value)))
            case "float": value = .float(Float(try number(sample.value)))
            case "double": value = .double(try number(sample.value))
            default: value = .string(sample.value)
            }
            let data: NBT = .compound(["id": .string("minecraft:cow"), "DeathTime": value, "Foreign": .long(9_007_199_254_740_993)])
            let bytes = try NBTWriter.encode(data)
            XCTAssertEqual(DeathPose.ticks(data), sample.ticks, "\(sample.type):\(sample.value)")
            XCTAssertEqual(LivingRootPose.dying(data), sample.ticks > 0)
            XCTAssertEqual(try NBTWriter.encode(data), bytes)
        }
        XCTAssertEqual(DeathPose.ticks(.compound([:])), 0)
        XCTAssertEqual(DeathPose.ticks(.compound(["DeathTime": .list(type: 4, [])])), 0)
    }

    func testDeathClipRootMatchesSavedNativeFramesAndKeepsRendererPrefixesBeforeTheFall() throws {
        let capture = try capture()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var checked = 0
        for sample in capture.samples {
            let profile = try XCTUnwrap(capture.profiles[sample.profile])
            guard !profile.sleepingPose else { continue }
            let entity = profile.entity(yaw: sample.yaw, ticks: 0)
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            let coordinates = appearance.placement(yaw: appearance.bodyYaw)
            let placement = coordinates.matrix(appearance.modelTransform(entity))
            let motion = EntityPartMotion(joints: [], deathAngle: DeathPose.angle(profile.kind)).placed(
                placement, root: appearance.reactionRoot(entity, coordinates: coordinates, offset: .zero))
            let actual = EntityMotion.sample(motion, at: Double(sample.ticks) / 20, clip: .death).matrix * placement
            let expected = normalized(try matrix(sample.matrix), profile: profile)
            for column in 0..<4 {
                for row in 0..<4 { XCTAssertEqual(actual[column][row], expected[column][row], accuracy: 0.00005, "\(sample.profile),\(sample.ticks)") }
            }
            checked += 1
        }
        XCTAssertEqual(checked, 1284)
    }

    func testWorldPreviewPickingLabelsAndFrozenFramesShareSavedDeathWithoutChangingNBT() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let profiles = try capture().profiles.values.filter(\.focused)
        XCTAssertEqual(profiles.count, 40)
        for profile in profiles {
            let entity = profile.entity()
            let before = try NBTWriter.encode(entity.data)
            let storedBed = profile.sleeping ? bed : nil
            var sections: [Int: SectionPage] = [:]
            if profile.sleeping {
                var indices = [UInt16](repeating: 0, count: 4096)
                indices[0] = 1
                sections = [0: SectionPage(y: 0, palette: [.air, bed], indices: indices)]
            }
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0, entities: [entity])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, cells: [], animate: true)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials, bed: storedBed)
            XCTAssertFalse(mesh.faces.isEmpty)
            XCTAssertEqual(packet.objects.count, mesh.faces.count)
            for (object, face) in zip(packet.objects, mesh.faces) {
                for (a, b) in zip(object.points, face.points) { XCTAssertLessThan(simd_length(SIMD3(a.x, a.y, a.z) - b), 0.00001) }
            }
            let preview = try EntityPreview.build(before: entity, after: entity, materials: materials, bed: storedBed)
            let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials, bed: storedBed))
            XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) })
            XCTAssertEqual(preview.shape?.faces, shape.faces)
            XCTAssertEqual(shape.labelPosition(at: 0), shape.labelPosition(at: 5))
            XCTAssertEqual(shape.labelPosition(at: 0), preview.shape?.labelPosition(at: 0))
            let first = try XCTUnwrap(shape.faces.first)
            let center = first.reduce(SIMD3<Float>.zero, +) / Float(first.count)
            let normal = simd_normalize(simd_cross(first[1] - first[0], first[2] - first[0]))
            XCTAssertNotNil(shape.intersection(origin: SIMD3<Double>(center + normal * 4), direction: SIMD3<Double>(-normal)))
            if profile.sleepingPose { XCTAssertEqual(EntityHeadPose.read(entity, models: models), .unavailable(.sleeping)) }
            XCTAssertEqual(try NBTWriter.encode(entity.data), before)
            XCTAssertEqual(entity.data["UUID"], .ints([1, 2, 3, 4]))
            XCTAssertEqual(entity.data["Empty"], .list(type: 4, []))
        }
    }

    func testLookAimsAtNativeDeathRootRaysIncludingNamesRidersAndCollapsedAxes() throws {
        let capture = try capture()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let kinds: Set<String> = ["cow", "spider", "camel", "shulker", "enderman", "horse", "donkey", "wolf", "cat", "armadillo", "zombie", "villager"]
        var checked = 0
        let start = ContinuousClock.now
        for sample in capture.samples where [4, 14].contains(sample.ticks) {
            let profile = try XCTUnwrap(capture.profiles[sample.profile])
            guard kinds.contains(profile.kind), !profile.sleepingPose else { continue }
            let desired = profile.entity(yaw: sample.yaw, ticks: sample.ticks)
            guard EntityHeadPose.read(desired, models: models).range != nil else { continue }
            let native = normalized(try matrix(sample.matrix), profile: profile) * (try head(desired, models: models).local)
            let origin = SIMD3<Double>(SIMD3(native.columns.3.x, native.columns.3.y, native.columns.3.z))
            let vector = native * SIMD4<Float>(0, 0, -1, 0)
            let target = origin + simd_normalize(SIMD3<Double>(SIMD3(vector.x, vector.y, vector.z))) * 4
            let source = rotated(desired, yaw: -61, pitch: 12)
            let result = EntityHeadPose.aim(source, models: models, to: target)
            if result == nil {
                let neutral = try head(rotated(source, yaw: Double(sample.yaw), pitch: 0), models: models).world
                let pivot = SIMD3<Double>(SIMD3(neutral.columns.3.x, neutral.columns.3.y, neutral.columns.3.z))
                func projection(_ vector: SIMD4<Float>) -> Double {
                    let direction = neutral * vector
                    return simd_dot(target - pivot, simd_normalize(SIMD3<Double>(SIMD3(direction.x, direction.y, direction.z))))
                }
                let pitch = atan2(projection(SIMD4(0, 1, 0, 0)), projection(SIMD4(0, 0, -1, 0))) * 180 / .pi
                print(
                    "STRUCTURA_DEATH_LOOK_FAILURE=profile=\(sample.profile),ticks=\(sample.ticks),yaw=\(sample.yaw),projected_pitch=\(pitch),lateral=\(projection(SIMD4(1, 0, 0, 0)))"
                )
            }
            let look = try XCTUnwrap(result, "\(sample.profile),\(sample.ticks),\(sample.yaw)")
            let actual = try head(rotated(source, yaw: look.x, pitch: look.y), models: models).world
            let pivot = SIMD3<Double>(SIMD3(actual.columns.3.x, actual.columns.3.y, actual.columns.3.z))
            let forward = actual * SIMD4<Float>(0, 0, -1, 0)
            XCTAssertGreaterThan(
                simd_dot(simd_normalize(SIMD3<Double>(SIMD3(forward.x, forward.y, forward.z))), simd_normalize(target - pivot)), 1 - 0.00000001)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 100)
        print("STRUCTURA_DEATH_LOOK=rays=\(checked),elapsed=\(start.duration(to: .now))")
    }

    private func head(_ entity: WorldEntity, models: ObjectModels) throws -> (local: simd_float4x4, world: simd_float4x4) {
        let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
        let root = try XCTUnwrap(models.parts[appearance.layer + (appearance.exactBaby ? "_BABY" : "")])
        let local = try XCTUnwrap(
            ArticulatedModel.anchor(
                root, name: EntityModelParts.isHorse(entity.data) ? "head_parts" : "head", data: entity.data, riding: appearance.riding,
                headYaw: appearance.headYaw))
        return (local, appearance.placement(yaw: appearance.bodyYaw).matrix(appearance.modelTransform(entity)) * local)
    }

    private func rotated(_ entity: WorldEntity, yaw: Double, pitch: Double) -> WorldEntity {
        WorldEntity(
            id: entity.id, position: entity.position, yaw: Float(yaw), data: EntityTransform.rotation(entity.data, yaw: yaw, pitch: pitch),
            vehicle: entity.vehicle)
    }

    private var bed: BlockState { BlockState(name: "minecraft:red_bed", properties: ["facing": "north", "occupied": "true", "part": "head"]) }

    private func number(_ text: String) throws -> Double {
        switch text {
        case "NaN": .nan
        case "Infinity": .infinity
        case "-Infinity": -.infinity
        default: try XCTUnwrap(Double(text))
        }
    }

    private func normalized(_ matrix: simd_float4x4, profile: NativeDeathRootProfile) -> simd_float4x4 {
        let reflected = !profile.sleepingPose && profile.kind != "shulker"
        return simd_float4x4(diagonal: SIMD4<Float>(reflected ? -1 : 1, 1, reflected ? -1 : 1, 1)) * matrix
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count, 16)
        return simd_float4x4(
            SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
            SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15]))
    }

    private func capture() throws -> Capture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeDeathRoots", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Capture.self, from: Data(contentsOf: url))
    }
}
