import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class FoxIdlePoseTests: XCTestCase {
    private struct Capture: Decodable {
        struct Profile: Decodable {
            let sitting: Bool
            let sleeping: Bool
            let crouching: Bool
            let baby: Bool
            var data: NBT {
                .compound([
                    "id": .string("minecraft:fox"), "Sitting": .byte(sitting ? 1 : 0), "Sleeping": .byte(sleeping ? 1 : 0),
                    "Crouching": .byte(crouching ? 1 : 0), "Age": .int(baby ? -100 : 0), "Foreign": .long(9_007_199_254_740_993),
                ])
            }
        }
        struct Sample: Decodable {
            let profile: String
            let seconds: Double
            let parts: [String: [Float]]
            let visibility: [String: Bool]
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

    func testAllSavedFoxFlagCombinationsMatchNativeStillAndIdleForAdultsAndBabies() throws {
        let capture = try JSONDecoder().decode(
            Capture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeFoxIdle.json")))
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 16)
        XCTAssertEqual(capture.samples.count, 64)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var maximumAngle = 0.0
        var maximumPosition: Float = 0
        var comparisons = 0
        var moving = 0
        for (name, profile) in capture.profiles {
            let samples = capture.samples.filter { $0.profile == name }
            XCTAssertEqual(Set(samples.map(\.seconds)), [0, 0.25, 1, 5])
            let first = try XCTUnwrap(samples.first { $0.seconds == 0 })
            let nativeMoves = samples.contains { $0.parts != first.parts }
            if nativeMoves { moving += 1 }
            let root = try XCTUnwrap(models.parts[profile.baby ? "FOX_BABY" : "FOX"])
            let data = profile.data
            let encoded = try NBTWriter.encode(data)
            let entity = WorldEntity(id: "minecraft:fox", position: .zero, yaw: 0, data: data)
            XCTAssertEqual(EntityAnimationClips.available(entity, models: models).contains(.idle), nativeMoves, name)
            let faces = ArticulatedModel.geometry(root, data: data, animate: true)
            XCTAssertEqual(faces.contains { $0.motion?.hasIdleAnimation == true }, nativeMoves, name)
            func actual(_ path: String, at seconds: Double?) throws -> simd_float4x4 {
                let key = path.split(separator: "/").last.map(String.init) ?? ""
                let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: key, data: data))
                let motion = ArticulatedModel.motion(root, name: key, data: data)
                var matrix = anchor
                if let seconds, let motion {
                    XCTAssertEqual(EntityMotion.sample(motion, at: seconds, clip: .still), .identity)
                    matrix = EntityMotion.sample(motion, at: seconds).matrix * anchor
                }
                if profile.baby, !path.isEmpty {
                    let group = path.split(separator: "/").first == "head" ? "young_head" : "young_body"
                    matrix = try XCTUnwrap(ArticulatedModel.anchor(root, name: group, data: data)).inverse * matrix
                }
                return matrix
            }
            for sample in samples {
                for (path, values) in sample.parts {
                    let key = path.split(separator: "/").last.map(String.init) ?? ""
                    XCTAssertEqual(EntityModelParts.visible(key, data: data), try XCTUnwrap(sample.visibility[path]), "\(name)/\(path)")
                    for time: Double? in sample.seconds == 0 ? [nil, sample.seconds] : [sample.seconds] {
                        var local = try actual(path, at: time)
                        if !path.isEmpty { local = try actual(path.split(separator: "/").dropLast().joined(separator: "/"), at: time).inverse * local }
                        let expected = EntityPartTransform.local(values)
                        let delta = rotation(local) * rotation(expected).inverse
                        let angle = 2 * atan2(simd_length(delta.imag), abs(delta.real))
                        XCTAssertLessThanOrEqual(angle, 0.001, "\(name)/\(path) at \(String(describing: time))")
                        maximumAngle = max(maximumAngle, angle)
                        for axis in 0..<3 {
                            let error = abs(local.columns.3[axis] - expected.columns.3[axis])
                            XCTAssertLessThanOrEqual(error, 0.003, "\(name)/\(path)")
                            maximumPosition = max(maximumPosition, error)
                        }
                        comparisons += 1
                    }
                }
            }
            XCTAssertEqual(try NBTWriter.encode(entity.data), encoded)
        }
        XCTAssertEqual(moving, 12)
        print(
            "STRUCTURA_FOX_IDLE=profiles=16,samples=64,comparisons=\(comparisons),moving=\(moving),maximum_angle_rad=\(maximumAngle),maximum_position=\(maximumPosition)"
        )
    }

    private func rotation(_ matrix: simd_float4x4) -> simd_quatd {
        func axis(_ vector: SIMD4<Float>) -> SIMD3<Double> { simd_normalize(SIMD3(Double(vector.x), Double(vector.y), Double(vector.z))) }
        return simd_normalize(simd_quatd(simd_double3x3(axis(matrix.columns.0), axis(matrix.columns.1), axis(matrix.columns.2))))
    }
}
