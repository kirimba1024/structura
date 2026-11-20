import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class NativeIdleFamilyTests: XCTestCase {
    private struct Capture: Decodable {
        struct Sample: Decodable {
            let kind: String?
            let layer: String?
            let seconds: Double
            let parts: [String: [Float]]
            let walk: Bool?
            let sleeping: Bool?
            let baby: Bool?
            let holding: Bool?
        }
        let version: String
        let clientSHA256: String
        let samples: [Sample]
        private enum CodingKeys: String, CodingKey {
            case version, samples
            case clientSHA256 = "client_sha256"
        }
    }

    func testEveryIdleFamilyMatchesNativeAnglesAtTheRequiredTimes() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let required: Set<Double> = [0, 0.25, 1, 5]
        var coverage: [String: Set<Double>] = [:]
        var maximumAngle = 0.0
        var maximumPosition: Float = 0
        var comparisons = 0
        var samples = 0
        var failures: [String] = []
        for name in ["NativeEntityIdle", "NativeSquidIdle", "NativeHumanoidIdle", "NativeIdleFamilies"] {
            let capture = try JSONDecoder().decode(
                Capture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/\(name).json")))
            XCTAssertEqual(capture.version, "1.21.1")
            XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
            for sample in capture.samples where sample.walk != true && required.contains(sample.seconds) {
                let id: String
                if let kind = sample.kind {
                    id = kind
                } else if sample.layer?.hasPrefix("TROPICAL_FISH") == true {
                    id = "tropical_fish"
                } else if sample.layer?.hasPrefix("PUFFERFISH") == true {
                    id = "pufferfish"
                } else {
                    id = try XCTUnwrap(sample.layer).lowercased()
                }
                let layer: String
                if sample.baby == true {
                    layer = "FOX_BABY"
                } else if let supplied = sample.layer {
                    layer = supplied
                } else {
                    layer = try XCTUnwrap(models.creatures[id]).layer
                }
                let root = try XCTUnwrap(models.parts[layer])
                var fields: [String: NBT] = ["id": .string("minecraft:" + id), "Foreign": .long(42)]
                if sample.sleeping == true { fields["Sleeping"] = .byte(1) }
                if sample.baby == true { fields["Age"] = .int(-100) }
                if sample.holding == true {
                    fields["HandItems"] = .list(type: 10, [.compound(["id": .string("minecraft:potion"), "Count": .byte(1)])])
                }
                let data = NBT.compound(fields)
                let animations = models.animations[id] ?? [:]
                func actual(_ path: String) throws -> simd_float4x4 {
                    let key = path.split(separator: "/").last.map(String.init) ?? ""
                    let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: key, data: data))
                    let motion = ArticulatedModel.motion(root, name: key, data: data, animations: animations)
                    return (motion.map { EntityMotion.sample($0, at: sample.seconds).matrix } ?? matrix_identity_float4x4) * anchor
                }
                let profile = "\(name)/\(layer)/holding=\(sample.holding == true)"
                coverage[profile, default: []].insert(sample.seconds)
                for (path, values) in sample.parts {
                    let parent = path.split(separator: "/").dropLast().joined(separator: "/")
                    let matrix = try actual(path)
                    var local = matrix
                    if !path.isEmpty { local = try actual(parent).inverse * matrix }
                    let expected = EntityPartTransform.local(values)
                    let delta = rotation(local) * rotation(expected).inverse
                    let angle = 2 * atan2(simd_length(delta.imag), abs(delta.real))
                    if angle.isFinite { maximumAngle = max(maximumAngle, angle) }
                    if !angle.isFinite || angle > 0.001 { failures.append("\(profile)/\(path) at \(sample.seconds): \(angle) rad") }
                    if name == "NativeIdleFamilies" {
                        let distance = simd_distance(SIMD3(local.columns.3.x, local.columns.3.y, local.columns.3.z), SIMD3(values[0], values[1], values[2]))
                        if distance.isFinite { maximumPosition = max(maximumPosition, distance) }
                        if !distance.isFinite || distance > 0.005 { failures.append("\(profile)/\(path) at \(sample.seconds): position \(distance)") }
                    }
                    comparisons += 1
                }
                samples += 1
            }
        }
        XCTAssertEqual(samples, 132)
        XCTAssertEqual(coverage.count, 33)
        for (profile, times) in coverage { XCTAssertEqual(times, required, profile) }
        XCTAssertGreaterThan(comparisons, 1000)
        XCTAssertEqual(Array(failures.prefix(30)), [], "\(failures.count) native discrepancies")
        let report: [String: Any] = [
            "profiles": coverage.count, "samples": samples, "parts": comparisons, "maximum_angle_rad": maximumAngle,
            "maximum_new_family_local_position_error": maximumPosition, "failures": failures.count,
        ]
        let bytes = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        print("STRUCTURA_NATIVE_IDLE_FAMILIES=" + String(decoding: bytes, as: UTF8.self))
    }

    func testNonLoopingCamelIdleFinishesWithoutUUIDRestartAndExplicitLoopTimeStillWorks() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures["camel"]).layer])
        let animations = try XCTUnwrap(models.animations["camel"])
        XCTAssertFalse(try XCTUnwrap(animations["idle"]).looping)
        let plain = NBT.compound(["id": .string("minecraft:camel"), "Foreign": .long(42)])
        let seeded = NBT.compound(["id": .string("minecraft:camel"), "UUID": .ints([1, 2, 3, 4]), "Foreign": .long(42)])
        let baseline = try XCTUnwrap(ArticulatedModel.motion(root, name: "head", data: plain, animations: animations))
        let motion = try XCTUnwrap(ArticulatedModel.motion(root, name: "head", data: seeded, animations: animations))
        XCTAssertNotEqual(motion.phaseTicks, baseline.phaseTicks)
        XCTAssertEqual(EntityMotion.sample(motion, at: 0.25), EntityMotion.sample(baseline, at: 0.25))
        XCTAssertEqual(EntityMotion.sample(motion, at: 5), EntityMotion.sample(motion, at: 5, clipTime: 5))
        XCTAssertEqual(EntityMotion.sample(motion, at: 10_000), EntityMotion.sample(motion, at: 5))
        XCTAssertNotEqual(EntityMotion.sample(motion, at: 1), EntityMotion.sample(motion, at: 5))
        XCTAssertEqual(EntityMotion.sample(motion, at: 5, clipTime: 1), EntityMotion.sample(motion, at: 1, clipTime: 1))
        XCTAssertEqual(EntityMotion.sample(motion, at: 5, clip: .still), .identity)
    }

    func testNativeCodBackfacesStayVisibleInSavedAndAnimatedPackets() throws {
        let materials = try TestResources.java1211Materials()
        let objects = try XCTUnwrap(materials.objects)
        let data = NBT.compound(["id": .string("minecraft:cod"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Foreign": .long(42)])
        let entity = WorldEntity(id: "minecraft:cod", position: .zero, yaw: 0, data: data)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let source = TerrainPacket(
            address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16,
            sourceFingerprint: 0, approximateStates: [])
        for animated in [false, true] {
            let packet = try ObjectMesher(library: objects, materials: materials).attach(to: source, column: column, animate: animated)
            XCTAssertFalse(packet.objects.isEmpty)
            XCTAssertTrue(packet.objects.allSatisfy { !$0.singleSided })
            XCTAssertEqual(packet.motions.isEmpty, !animated)
        }
        XCTAssertEqual(entity.data, data)
    }

    private func rotation(_ matrix: simd_float4x4) -> simd_quatd {
        func axis(_ vector: SIMD4<Float>) -> SIMD3<Double> { simd_normalize(SIMD3(Double(vector.x), Double(vector.y), Double(vector.z))) }
        return simd_normalize(simd_quatd(simd_double3x3(axis(matrix.columns.0), axis(matrix.columns.1), axis(matrix.columns.2))))
    }
}
