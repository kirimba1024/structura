import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class EntityIdleMotionTests: XCTestCase {
    private struct Native: Decodable {
        struct Sample: Decodable {
            let layer: String
            let seconds: Double
            let parts: [String: [Float]]
            let sleeping: Bool?
            let baby: Bool?
        }
        let version: String
        let clientSHA256: String
        let samples: [Sample]
        private enum CodingKeys: String, CodingKey {
            case version, samples
            case clientSHA256 = "client_sha256"
        }
    }

    func testIdleFramesMatchNativeClientAcrossTwelveModelProfiles() throws {
        let native = try JSONDecoder().decode(
            Native.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeEntityIdle.json")))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSHA256.count, 64)
        XCTAssertEqual(native.samples.count, 56)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var comparisons = 0
        for sample in native.samples where sample.sleeping != true {
            let root = try XCTUnwrap(models.parts[sample.layer])
            let kind =
                sample.layer.hasPrefix("TROPICAL_FISH") ? "tropical_fish" : sample.layer.hasPrefix("PUFFERFISH") ? "pufferfish" : sample.layer.lowercased()
            let data = entity(kind).data
            for (path, _) in sample.parts {
                guard let name = path.split(separator: "/").last.map(String.init), let motion = ArticulatedModel.motion(root, name: name, data: data) else {
                    continue
                }
                XCTAssertTrue(motion.valid)
                let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: data))
                var expected = matrix_identity_float4x4
                var parts: [String] = []
                for name in path.split(separator: "/") {
                    parts.append(String(name))
                    expected *= EntityPartTransform.local(try XCTUnwrap(sample.parts[parts.joined(separator: "/")]))
                }
                let actual = EntityMotion.sample(motion, at: sample.seconds).matrix * anchor
                for point: SIMD4<Float> in [.init(0, 0, 0, 1), .init(2, 8, -3, 1)] {
                    let first = actual * point
                    let second = expected * point
                    for axis in 0..<3 {
                        XCTAssertEqual(first[axis], second[axis], accuracy: 0.003, "\(sample.layer)/\(path) at \(sample.seconds), axis \(axis)")
                    }
                }
                comparisons += 1
            }
        }
        XCTAssertGreaterThan(comparisons, 120)
    }

    func testSleepingFoxIdleMatchesNativeHeadMotionWithoutMovingItsBody() throws {
        let native = try JSONDecoder().decode(
            Native.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeEntityIdle.json")))
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for baby in [false, true] {
            let root = try XCTUnwrap(models.parts[baby ? "FOX_BABY" : "FOX"])
            let fox = entity("fox", extra: ["Sleeping": .byte(1), "Age": .int(baby ? -24000 : 0)])
            let original = fox.data
            XCTAssertTrue(EntityAnimationClips.available(fox, models: models).contains(.idle))
            XCTAssertFalse(EntityAnimationClips.available(fox, models: models).contains(.walk))
            let samples = native.samples.filter { $0.sleeping == true && $0.baby == baby }
            XCTAssertEqual(samples.count, 4)
            let zero = try XCTUnwrap(samples.first { $0.seconds == 0 }?.parts["head"])
            let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: fox.data))
            let parent = anchor * EntityPartTransform.local(zero).inverse
            let motion = try XCTUnwrap(ArticulatedModel.motion(root, name: "head", data: fox.data))
            let body = ArticulatedModel.motion(root, name: "body", data: fox.data)
            for sample in samples {
                let expected = parent * EntityPartTransform.local(try XCTUnwrap(sample.parts["head"]))
                let actual = EntityMotion.sample(motion, at: sample.seconds).matrix * anchor
                for point: SIMD4<Float> in [.init(0, 0, 0, 1), .init(2, 8, -3, 1)] {
                    for axis in 0..<3 {
                        XCTAssertEqual((actual * point)[axis], (expected * point)[axis], accuracy: 0.003, "baby=\(baby), t=\(sample.seconds)")
                    }
                }
                XCTAssertEqual(EntityMotion.sample(motion, at: sample.seconds, clip: .still), .identity)
                XCTAssertEqual(body.map { EntityMotion.sample($0, at: sample.seconds) } ?? .identity, .identity)
            }
            XCTAssertEqual(fox.data, original)
        }
    }

    func testFoxIdleIsUnavailableWithoutTheSavedSleepingPose() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for extra: [String: NBT] in [
            [:], ["Sitting": .byte(1)], ["Crouching": .byte(1)], ["Sleeping": .int(2)], ["Sleeping": .string("true")],
            ["Sleeping": .byte(1), "Crouching": .byte(1)], ["Sleeping": .byte(1), "DeathTime": .short(1)],
        ] {
            XCTAssertFalse(EntityAnimationClips.available(entity("fox", extra: extra), models: models).contains(.idle))
        }
        let foreign = WorldEntity(id: "example:fox", position: .zero, yaw: 0, data: .compound(["id": .string("example:fox"), "Sleeping": .byte(1)]))
        XCTAssertEqual(EntityAnimationClips.available(foreign, models: models), [.still])
    }

    func testNestedChannelsPreserveRestHierarchyAndEntityPlacement() {
        let parent: [Float] = [2, 3, 4, 0.3, -0.4, 0.1, 2, 0.5, 3]
        let child: [Float] = [-2, 7, 1, -0.2, 0.1, 0.4, 0.75, 1.25, 1]
        let first = EntityPartMotion.Joint(parent: matrix_identity_float4x4, rest: parent, channels: [.init(4, amplitude: 0.7, frequency: 0.4)])
        let second = EntityPartMotion.Joint(
            parent: EntityPartTransform.local(parent), rest: child,
            channels: [.init(0, amplitude: 2, frequency: 0.2), .init(5, amplitude: -0.5, frequency: 0.3)])
        let placement = EntityPartTransform.local([7, -4, 9, 0.2, 1.4, -0.3, 0.6, 0.6, 0.6])
        let motion = EntityPartMotion(joints: [first, second], placement: placement)
        XCTAssertTrue(motion.valid)
        let rest = placement * EntityPartTransform.local(parent) * EntityPartTransform.local(child)
        for seconds in [0.0, 0.25, 1, 5] {
            var a = parent
            var b = child
            a[4] += 0.7 * Float(sin(seconds * 20 * Double(Float(0.4))))
            b[0] += 2 * Float(sin(seconds * 20 * Double(Float(0.2))))
            b[5] -= 0.5 * Float(sin(seconds * 20 * Double(Float(0.3))))
            let actual = EntityMotion.sample(motion, at: seconds).matrix * rest
            let expected = placement * EntityPartTransform.local(a) * EntityPartTransform.local(b)
            for column in 0..<4 { for row in 0..<4 { XCTAssertEqual(actual[column][row], expected[column][row], accuracy: 0.00005) } }
        }
        XCTAssertEqual(EntityMotion.sample(motion, at: .nan), .identity)
    }

    func testUUIDPhaseIsStableAndDifferentBetweenCreatures() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["BLAZE"])
        let first = entity("blaze", uuid: [1, 2, 3, 4])
        let second = entity("blaze", uuid: [1, 2, 3, 5])
        let motion = try XCTUnwrap(ArticulatedModel.motion(root, name: "part0", data: first.data))
        let reopened = try XCTUnwrap(ArticulatedModel.motion(root, name: "part0", data: first.data))
        let other = try XCTUnwrap(ArticulatedModel.motion(root, name: "part0", data: second.data))
        XCTAssertEqual(motion, reopened)
        XCTAssertNotEqual(motion.phaseTicks, other.phaseTicks)
        XCTAssertEqual(EntityMotion.sample(motion, at: 10_000), EntityMotion.sample(reopened, at: 10_000))
        XCTAssertNotEqual(EntityMotion.sample(motion, at: 0), EntityMotion.sample(other, at: 0))
        XCTAssertEqual(first.data["Foreign"], .long(42))
    }

    func testFirstGroupPreparesMotionForPreviewAndKeepsWorldGeometryStatic() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        for kind in ["blaze", "ghast", "cod", "salmon", "tadpole", "tropical_fish", "pufferfish", "zombie", "skeleton"] {
            let saved = entity(kind, uuid: [1, 2, 3, 4])
            let original = saved.data
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
            let source = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let mesher = ObjectMesher(library: library, materials: materials)
            let world = try mesher.attach(to: source, column: column)
            let preview = try mesher.attach(to: source, column: column, animate: true)
            XCTAssertTrue(world.motions.isEmpty, kind)
            XCTAssertTrue(world.objects.allSatisfy { $0.motionIndex == 0 }, kind)
            XCTAssertFalse(preview.motions.isEmpty, kind)
            XCTAssertTrue(preview.motions.allSatisfy(\.valid), kind)
            func positions(_ quads: [ObjectQuad]) -> [SIMD3<Int>: Int] {
                let values = quads.flatMap(\.points).map { point in
                    SIMD3<Int>(Int((point.x * 10_000).rounded()), Int((point.y * 10_000).rounded()), Int((point.z * 10_000).rounded()))
                }
                return Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
            }
            XCTAssertEqual(positions(world.objects), positions(preview.objects), kind)
            XCTAssertEqual(saved.data, original)
            XCTAssertFalse(try SelectionModel.build(SurfaceMesh.build(entity: saved, materials: materials), materials: materials).motions.isEmpty, kind)
        }
    }

    func testStaticModelsDoNotReceiveHumanArmMotionAndSavedStatesStayStill() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for kind in ["cow", "iron_golem", "snow_golem", "frog", "pillager", "armor_stand"] {
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[kind]).layer])
            XCTAssertTrue(
                ArticulatedModel.geometry(root, data: entity(kind).data, animate: true).allSatisfy {
                    $0.motion.map { EntityMotion.sample($0, at: 1) == .identity } ?? true
                }, kind)
        }
        for extra: [String: NBT] in [["DeathTime": .short(1)], ["SleepingX": .int(0), "SleepingY": .int(0), "SleepingZ": .int(0)]] {
            let root = try XCTUnwrap(models.parts["ZOMBIE"])
            let saved = entity("zombie", extra: extra)
            XCTAssertTrue(ArticulatedModel.geometry(root, data: saved.data, animate: true).allSatisfy { $0.motion == nil })
        }
    }

    private func entity(_ kind: String, uuid: [Int32]? = nil, extra: [String: NBT] = [:]) -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Foreign": .long(42),
        ]
        if let uuid { fields["UUID"] = .ints(uuid) }
        fields.merge(extra) { _, new in new }
        return WorldEntity(id: "minecraft:" + kind, position: .init(0.5, 0, 0.5), yaw: 0, data: .compound(fields))
    }
}
