import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class EquippedIdlePoseTests: XCTestCase {
    private struct Capture: Decodable {
        struct Profile: Decodable {
            let kind: String
            let left: Bool
            let main: Bool
            let off: Bool
            let count: Int32
            let pitch: Float
            var data: NBT {
                var fields: [String: NBT] = [
                    "id": .string("minecraft:" + kind), "LeftHanded": .byte(left ? 1 : 0), "Rotation": .list(type: 5, [.float(0), .float(pitch)]),
                    "Foreign": .long(9_007_199_254_740_993),
                ]
                let mainStack = NBT.compound(["id": .string("minecraft:iron_sword"), "count": .int(count)])
                let offStack = NBT.compound(["id": .string("minecraft:gold_ingot"), "count": .int(count)])
                if kind == "player" {
                    var items: [NBT] = []
                    if main, case .compound(var stack) = mainStack {
                        stack["Slot"] = .byte(0)
                        items.append(.compound(stack))
                    }
                    if off, case .compound(var stack) = offStack {
                        stack["Slot"] = .byte(-106)
                        items.append(.compound(stack))
                    }
                    fields["Inventory"] = .list(type: 10, items)
                    fields["SelectedItemSlot"] = .int(0)
                } else {
                    fields["HandItems"] = .list(type: 10, [main ? mainStack : .compound([:]), off ? offStack : .compound([:])])
                }
                return .compound(fields)
            }
        }
        struct Sample: Decodable {
            let profile: String
            let seconds: Double
            let walk: Bool
            let parts: [String: [Float]]
        }
        let version: String
        let clientSHA256: String
        let traitsSHA256: String
        let profiles: [String: Profile]
        let samples: [Sample]
        private enum CodingKeys: String, CodingKey {
            case version, profiles, samples
            case clientSHA256 = "client_sha256"
            case traitsSHA256 = "pose_traits_sha256"
        }
    }

    func testEquippedIdleAndWalkMatchNativeEntityTypesRendererHandPosesAndSavedPitch() throws {
        let capture = try JSONDecoder().decode(
            Capture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeEquippedIdle.json")))
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 84)
        XCTAssertEqual(capture.samples.count, 672)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let traits = try EntityPoseTraits.java1211.get()
        XCTAssertEqual(traits.fingerprint.map { String(format: "%02x", $0) }.joined(), capture.traitsSHA256)
        XCTAssertEqual(traits.piglinLoved.count, 25)
        var maximumAngle = 0.0
        var maximumPosition: Float = 0
        var comparisons = 0
        for (name, profile) in capture.profiles {
            let samples = capture.samples.filter { $0.profile == name }
            for walk in [false, true] { XCTAssertEqual(Set(samples.filter { $0.walk == walk }.map(\.seconds)), [0, 0.25, 1, 5]) }
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[profile.kind]).layer])
            let data = profile.data
            let encoded = try NBTWriter.encode(data)
            let entity = WorldEntity(id: "minecraft:" + profile.kind, position: .zero, yaw: 0, data: data)
            XCTAssertTrue(EntityAnimationClips.available(entity, models: models).contains(.idle), name)
            if profile.kind == "piglin", profile.off, profile.count > 0 {
                XCTAssertEqual(EntityHeadPose.read(entity, models: models), .unavailable(.nativeAnimation))
            } else {
                XCTAssertNotNil(EntityHeadPose.read(entity, models: models).range, name)
            }
            for sample in samples {
                func actual(_ path: String) throws -> simd_float4x4 {
                    let key = path.split(separator: "/").last.map(String.init) ?? ""
                    let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: key, data: data))
                    let motion = ArticulatedModel.motion(root, name: key, data: data)
                    if let motion { XCTAssertEqual(EntityMotion.sample(motion, at: sample.seconds, clip: .still), .identity) }
                    return (motion.map { EntityMotion.sample($0, at: sample.seconds, clip: sample.walk ? .walk : .idle).matrix } ?? matrix_identity_float4x4)
                        * anchor
                }
                for (path, values) in sample.parts {
                    var local = try actual(path)
                    if !path.isEmpty { local = try actual(path.split(separator: "/").dropLast().joined(separator: "/")).inverse * local }
                    let expected = EntityPartTransform.local(values)
                    let delta = rotation(local) * rotation(expected).inverse
                    let angle = 2 * atan2(simd_length(delta.imag), abs(delta.real))
                    XCTAssertLessThanOrEqual(angle, 0.001, "\(name)/\(path) at \(sample.seconds), walk \(sample.walk)")
                    maximumAngle = max(maximumAngle, angle)
                    for axis in 0..<3 {
                        let error = abs(local.columns.3[axis] - expected.columns.3[axis])
                        XCTAssertLessThanOrEqual(error, 0.003, "\(name)/\(path)")
                        maximumPosition = max(maximumPosition, error)
                    }
                    comparisons += 1
                }
            }
            XCTAssertEqual(try NBTWriter.encode(entity.data), encoded)
        }
        print(
            "STRUCTURA_EQUIPPED_IDLE=profiles=84,samples=672,comparisons=\(comparisons),maximum_angle_rad=\(maximumAngle),maximum_position=\(maximumPosition)")
    }

    func testZeroCountHandsHaveNoItemGeometryOrPoseAndMalformedCountsStayVisibleInIssues() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        func packet(_ data: NBT) throws -> TerrainPacket {
            let entity = WorldEntity(id: try XCTUnwrap(data["id"]?.text), position: .zero, yaw: 0, data: data)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let source = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            return try ObjectMesher(library: models, materials: materials).attach(to: source, column: column)
        }
        for kind in ["piglin", "pillager"] {
            let baseline = try packet(.compound(["id": .string("minecraft:" + kind)]))
            for count: NBT in [.byte(0), .short(0), .int(0), .long(0), .string("unknown")] {
                let stack = NBT.compound(["id": .string("minecraft:gold_ingot"), "count": count])
                let data = NBT.compound([
                    "id": .string("minecraft:" + kind), "HandItems": .list(type: 10, [.compound([:]), stack]), "Foreign": .long(42),
                ])
                let encoded = try NBTWriter.encode(data)
                let result = try packet(data)
                if count.integer == 0 {
                    XCTAssertFalse(HumanoidPose.admiring(data))
                    XCTAssertEqual(result.objects.count, baseline.objects.count)
                    var remaining = baseline.objects.flatMap(\.points)
                    for point in result.objects.flatMap(\.points) {
                        guard let index = remaining.firstIndex(where: { simd_distance($0, point) < 0.000001 }) else {
                            XCTFail("A zero-count stack changed the creature geometry: \(kind)")
                            break
                        }
                        remaining.remove(at: index)
                    }
                    XCTAssertTrue(remaining.isEmpty, kind)
                    XCTAssertTrue(result.issues.isEmpty)
                } else {
                    XCTAssertTrue(result.issues.contains { $0.contains("Hand item count is invalid") })
                }
                XCTAssertEqual(try NBTWriter.encode(data), encoded)
            }
        }
    }

    private func rotation(_ matrix: simd_float4x4) -> simd_quatd {
        func axis(_ vector: SIMD4<Float>) -> SIMD3<Double> { simd_normalize(SIMD3(Double(vector.x), Double(vector.y), Double(vector.z))) }
        return simd_normalize(simd_quatd(simd_double3x3(axis(matrix.columns.0), axis(matrix.columns.1), axis(matrix.columns.2))))
    }
}
