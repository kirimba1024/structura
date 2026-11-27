import Assets
import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Meshing

final class SleepingSpecialRootTests: XCTestCase {
    private struct Capture: Decodable {
        struct Sample: Decodable {
            let profile: String
            let yaw: Float
            let death: Int16
            let matrix: [Float]
        }
        struct Numeric: Decodable {
            let type: String
            let value: String
            let integer: Int32
        }
        let version: String
        let clientSHA256: String
        let profiles: [String: Profile]
        let samples: [Sample]
        let numericInputs: [Numeric]
        private enum CodingKeys: String, CodingKey {
            case version, profiles, samples
            case clientSHA256 = "client_sha256"
            case numericInputs = "numeric_inputs"
        }
    }

    private struct Profile: Decodable {
        let kind: String
        let value: Int32
        let baby: Bool
        let sitting: Bool
        let face: Int8
        let named: Bool
        let rider: Bool
        let facing: String
        let sleepingPose: Bool
        let eye: Float
        let pitch: Float
        let vehicleYaw: Float

        func entity(yaw: Float, death: Int16) -> WorldEntity {
            var fields: [String: NBT] = [
                "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
                "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
                "SleepingX": .int(0), "SleepingY": .int(64), "SleepingZ": .int(0), "DeathTime": .short(death),
                "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
            ]
            switch kind {
            case "camel":
                fields["Age"] = .int(baby ? -100 : 0)
                fields["LastPoseTick"] = .long(sitting ? -1234 : 1234)
            case "pufferfish": fields["PuffState"] = .int(value)
            case "slime", "magma_cube", "phantom": fields["Size"] = .int(value)
            case "wither": fields["Invul"] = .int(value)
            case "shulker": fields["AttachFace"] = .byte(face)
            default: break
            }
            if named { fields["CustomName"] = .string("Dinnerbone") }
            return WorldEntity(
                id: "minecraft:" + kind, position: .zero, yaw: yaw, data: .compound(fields),
                vehicle: rider ? .init(id: "minecraft:horse", yaw: vehicleYaw) : nil)
        }
    }

    func testSleepingRootsMatchNativeFamiliesBedsPassengersNamesAndDeath() throws {
        let capture = try capture()
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 380)
        XCTAssertEqual(capture.samples.count, 1520)
        XCTAssertEqual(
            Set(capture.profiles.values.map(\.kind)), ["camel", "pufferfish", "slime", "magma_cube", "phantom", "wither", "cow", "spider", "shulker"])
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var maximum: Float = 0
        var mismatches: [String] = []
        for sample in capture.samples {
            let profile = try XCTUnwrap(capture.profiles[sample.profile])
            let entity = profile.entity(yaw: sample.yaw, death: sample.death)
            let bytes = try NBTWriter.encode(entity.data)
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            let bed = profile.facing == "none" ? nil : BlockState(name: "minecraft:red_bed", properties: ["facing": profile.facing])
            XCTAssertEqual(LivingRootPose.usesSleepingPose(entity.data), profile.sleepingPose)
            XCTAssertEqual(LivingRootPose.asleep(entity), profile.sleepingPose && sample.death == 0)
            XCTAssertEqual(try XCTUnwrap(EntityBounds.standingEyeHeight(entity)), profile.eye, accuracy: 0.00001)
            let actual = appearance.placement(yaw: appearance.bodyYaw).matrix(appearance.modelTransform(entity, bed: bed))
            let reflected = !profile.sleepingPose && profile.kind != "shulker"
            let expected = simd_float4x4(diagonal: SIMD4<Float>(reflected ? -1 : 1, 1, reflected ? -1 : 1, 1)) * (try matrix(sample.matrix))
            var difference: Float = 0
            for column in 0..<4 { for row in 0..<4 { difference = max(difference, abs(actual[column][row] - expected[column][row])) } }
            maximum = max(maximum, difference)
            if difference >= 0.00005 { mismatches.append("\(sample.profile):\(profile.kind),yaw=\(sample.yaw),death=\(sample.death),error=\(difference)") }
            XCTAssertEqual(try NBTWriter.encode(entity.data), bytes)
        }
        XCTAssertTrue(mismatches.isEmpty, "\(mismatches.count) mismatches: " + mismatches.prefix(12).joined(separator: "; "))
        print("STRUCTURA_SLEEPING_ROOTS=profiles=380,samples=1520,maximum_world_matrix_error=\(maximum)")
    }

    func testSleepingCoordinatesKeepNativeNumericReadsAndOriginalTypes() throws {
        let samples = try capture().numericInputs
        XCTAssertEqual(samples.count, 19)
        for sample in samples {
            let value = try NativeNamedRootProfile.tag(type: sample.type, value: sample.value)
            let data: NBT = .compound(["SleepingX": value, "SleepingY": value, "SleepingZ": value, "Foreign": .long(9_007_199_254_740_993)])
            let bytes = try NBTWriter.encode(data)
            let expected = value.javaInt.map { BlockPosition(x: Int($0), y: Int($0), z: Int($0)) }
            XCTAssertEqual(LivingRootPose.sleepingPosition(data), expected, "\(sample.type):\(sample.value)")
            if let expected { XCTAssertEqual(expected.x, Int(sample.integer)) }
            XCTAssertEqual(try NBTWriter.encode(data), bytes)
        }
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count, 16)
        return simd_float4x4(
            SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
            SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15]))
    }

    private func capture() throws -> Capture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeSleepingRoots", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Capture.self, from: Data(contentsOf: url))
    }
}
