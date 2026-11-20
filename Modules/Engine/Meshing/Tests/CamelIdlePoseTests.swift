import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class CamelIdlePoseTests: XCTestCase {
    private struct Capture: Decodable {
        struct Profile: Decodable {
            let sitting: Bool
            let baby: Bool
            let pitch: Float
            var data: NBT {
                .compound([
                    "id": .string("minecraft:camel"), "LastPoseTick": .long(sitting ? -1234 : 1234), "Age": .int(baby ? -100 : 0),
                    "Rotation": .list(type: 5, [.float(0), .float(pitch)]), "UUID": .ints([1, 2, 3, 4]), "Foreign": .long(42),
                ])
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

    func testIdleKeepsNativeStandingAndSittingPosesSavedPitchAndYoungProportions() throws {
        let capture = try JSONDecoder().decode(
            Capture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeCamelIdle.json")))
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 12)
        XCTAssertEqual(capture.samples.count, 48)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let animations = try XCTUnwrap(models.animations["camel"])
        var maximumAngle = 0.0
        var maximumPosition: Float = 0
        var comparisons = 0
        for (name, profile) in capture.profiles {
            let samples = capture.samples.filter { $0.profile == name }
            XCTAssertEqual(Set(samples.map(\.seconds)), [0, 0.25, 1, 5])
            let first = try XCTUnwrap(samples.first { $0.seconds == 0 })
            XCTAssertTrue(samples.contains { $0.parts != first.parts }, name)
            let root = try XCTUnwrap(models.parts[profile.baby ? "CAMEL_BABY" : "CAMEL"])
            let inversePlacement = EntityPartTransform.local(root.transform).inverse
            let data = profile.data
            let encoded = try NBTWriter.encode(data)
            let entity = WorldEntity(id: "minecraft:camel", position: .zero, yaw: 0, data: data)
            XCTAssertTrue(EntityAnimationClips.available(entity, models: models).contains(.idle), name)
            let faces = ArticulatedModel.geometry(root, data: data, animate: true, animations: animations)
            XCTAssertTrue(faces.contains { $0.motion?.hasIdleAnimation == true }, name)
            for sample in samples {
                func actual(_ path: String) throws -> simd_float4x4 {
                    let key = path.split(separator: "/").last.map(String.init) ?? ""
                    let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: key, data: data))
                    let motion = ArticulatedModel.motion(root, name: key, data: data, animations: animations)
                    if let motion { XCTAssertEqual(EntityMotion.sample(motion, at: sample.seconds, clip: .still), .identity) }
                    return inversePlacement * (motion.map { EntityMotion.sample($0, at: sample.seconds).matrix } ?? matrix_identity_float4x4) * anchor
                }
                for (path, values) in sample.parts {
                    var local = try actual(path)
                    if !path.isEmpty { local = try actual(path.split(separator: "/").dropLast().joined(separator: "/")).inverse * local }
                    let expected = EntityPartTransform.local(values)
                    let delta = rotation(local) * rotation(expected).inverse
                    let angle = 2 * atan2(simd_length(delta.imag), abs(delta.real))
                    XCTAssertLessThanOrEqual(angle, 0.001, "\(name)/\(path) at \(sample.seconds)")
                    maximumAngle = max(maximumAngle, angle)
                    for axis in 0..<3 {
                        let error = abs(local.columns.3[axis] - expected.columns.3[axis])
                        XCTAssertLessThanOrEqual(error, 0.003, "\(name)/\(path) at \(sample.seconds)")
                        maximumPosition = max(maximumPosition, error)
                    }
                    comparisons += 1
                }
            }
            XCTAssertEqual(try NBTWriter.encode(entity.data), encoded)
        }
        print("STRUCTURA_CAMEL_IDLE=profiles=12,samples=48,parts=\(comparisons),maximum_angle_rad=\(maximumAngle),maximum_position=\(maximumPosition)")
    }

    private func rotation(_ matrix: simd_float4x4) -> simd_quatd {
        func axis(_ vector: SIMD4<Float>) -> SIMD3<Double> { simd_normalize(SIMD3(Double(vector.x), Double(vector.y), Double(vector.z))) }
        return simd_normalize(simd_quatd(simd_double3x3(axis(matrix.columns.0), axis(matrix.columns.1), axis(matrix.columns.2))))
    }
}
