import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class SavedIdlePoseTests: XCTestCase {
    private struct Capture: Decodable {
        struct Profile: Decodable {
            let kind: String
            let grounded: Bool
            let speed: Double
            let anger: Int32
            let carrying: Bool
            var data: NBT {
                var fields: [String: NBT] = [
                    "id": .string("minecraft:" + kind), "OnGround": .byte(grounded ? 1 : 0),
                    "Motion": .list(type: 6, [.double(speed), .double(0), .double(0)]), "AngerTime": .int(anger), "Foreign": .long(42),
                ]
                if carrying { fields["carriedBlockState"] = .compound(["Name": .string("minecraft:stone")]) }
                return .compound(fields)
            }
        }
        struct Sample: Decodable {
            let profile: String
            let seconds: Double
            let parts: [String: [Float]]
        }
        let version: String
        let clientSHA256: String
        let profiles: [String: Profile]
        let samples: [Sample]
        private enum CodingKeys: String, CodingKey {
            case version, profiles, samples
            case clientSHA256 = "client_sha256"
        }
    }

    func testSavedBeeAndCarryingEndermanAgreeWithNativePosesAndActualIdleAvailability() throws {
        let capture = try JSONDecoder().decode(
            Capture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeSavedIdle.json")))
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 6)
        XCTAssertEqual(capture.samples.count, 24)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var maximumAngle = 0.0
        var comparisons = 0
        var moving = 0
        for (name, profile) in capture.profiles {
            let samples = capture.samples.filter { $0.profile == name }
            XCTAssertEqual(Set(samples.map(\.seconds)), [0, 0.25, 1, 5])
            let first = try XCTUnwrap(samples.first { $0.seconds == 0 })
            let nativeMoves = samples.contains { $0.parts != first.parts }
            let data = profile.data
            let entity = WorldEntity(id: "minecraft:" + profile.kind, position: .zero, yaw: 0, data: data)
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[profile.kind]).layer])
            XCTAssertEqual(EntityAnimationClips.available(entity, models: models).contains(.idle), nativeMoves, name)
            let faces = ArticulatedModel.geometry(root, data: data, animate: true)
            XCTAssertEqual(faces.contains { $0.motion?.hasIdleAnimation == true }, nativeMoves, name)
            if nativeMoves { moving += 1 }
            for sample in samples {
                func actual(_ path: String) throws -> simd_float4x4 {
                    let key = path.split(separator: "/").last.map(String.init) ?? ""
                    let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: key, data: data))
                    let motion = ArticulatedModel.motion(root, name: key, data: data)
                    if let motion { XCTAssertEqual(EntityMotion.sample(motion, at: sample.seconds, clip: .still), .identity) }
                    return (motion.map { EntityMotion.sample($0, at: sample.seconds).matrix } ?? matrix_identity_float4x4) * anchor
                }
                for (path, values) in sample.parts {
                    var local = try actual(path)
                    if !path.isEmpty { local = try actual(path.split(separator: "/").dropLast().joined(separator: "/")).inverse * local }
                    let expected = EntityPartTransform.local(values)
                    let delta = rotation(local) * rotation(expected).inverse
                    let angle = 2 * atan2(simd_length(delta.imag), abs(delta.real))
                    XCTAssertLessThanOrEqual(angle, 0.001, "\(name)/\(path) at \(sample.seconds)")
                    maximumAngle = max(maximumAngle, angle)
                    for axis in 0..<3 { XCTAssertEqual(local.columns.3[axis], expected.columns.3[axis], accuracy: 0.003, "\(name)/\(path)") }
                    comparisons += 1
                }
            }
            XCTAssertEqual(entity.data, data)
        }
        XCTAssertEqual(moving, 3)
        print("STRUCTURA_SAVED_IDLE=profiles=6,samples=24,parts=\(comparisons),moving=\(moving),maximum_angle_rad=\(maximumAngle)")
    }

    func testInvalidConsumedBeeFieldsStayUnknownAndAppearInPacketIssues() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for (key, invalid): (String, NBT) in [
            ("OnGround", .string("true")), ("Motion", .list(type: 6, [.double(0)])),
            ("Motion", .list(type: 6, [.double(.nan), .double(0), .double(0)])), ("AngerTime", .string("angry")), ("AngerTime", .long(Int64.max)),
        ] {
            var fields: [String: NBT] = [
                "id": .string("minecraft:bee"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
                "OnGround": .byte(1), "Foreign": .long(42),
            ]
            fields[key] = invalid
            let data = NBT.compound(fields)
            let encoded = try NBTWriter.encode(data)
            let entity = WorldEntity(id: "minecraft:bee", position: .zero, yaw: 0, data: data)
            XCTAssertFalse(EntityAnimationClips.available(entity, models: models).contains(.idle))
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let source = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            for animated in [false, true] {
                let packet = try ObjectMesher(library: models, materials: materials).attach(to: source, column: column, animate: animated)
                XCTAssertTrue(packet.issues.contains { $0.contains("Bee idle") && $0.contains(key) }, key)
            }
            XCTAssertEqual(entity.data["Foreign"], .long(42))
            XCTAssertEqual(try NBTWriter.encode(entity.data), encoded)
        }
    }

    func testBeeUsesNativeVelocityThresholdAndOnlyReadsMotionWhenGrounded() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let cases: [(grounded: NBT?, motion: NBT?, idle: Bool)] = [
            (nil, nil, true), (.byte(1), nil, false),
            (.byte(1), .list(type: 6, [.double(0.0003), .double(0), .double(0)]), false),
            (.byte(1), .list(type: 6, [.double(-0.0004), .double(0), .double(0)]), true),
            (.byte(1), .list(type: 6, [.double(0.0002), .double(0.0002), .double(0.0002)]), true),
            (.byte(0), .string("not consumed"), true),
        ]
        for (grounded, motion, idle) in cases {
            var fields: [String: NBT] = ["id": .string("minecraft:bee")]
            fields["OnGround"] = grounded
            fields["Motion"] = motion
            let entity = WorldEntity(id: "minecraft:bee", position: .zero, yaw: 0, data: .compound(fields))
            XCTAssertEqual(EntityAnimationClips.available(entity, models: models).contains(.idle), idle)
            XCTAssertNil(EntityIdleMotion.limitation(entity.data))
        }
    }

    private func rotation(_ matrix: simd_float4x4) -> simd_quatd {
        func axis(_ vector: SIMD4<Float>) -> SIMD3<Double> { simd_normalize(SIMD3(Double(vector.x), Double(vector.y), Double(vector.z))) }
        return simd_normalize(simd_quatd(simd_double3x3(axis(matrix.columns.0), axis(matrix.columns.1), axis(matrix.columns.2))))
    }
}
