import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class HumanoidIdleTests: XCTestCase {
    private struct Native: Decodable {
        struct Sample: Decodable {
            let kind: String
            let seconds: Double
            let holding: Bool
            let walk: Bool
            let parts: [String: [Float]]
        }
        let version: String
        let rest: [String: [String: [Float]]]
        let samples: [Sample]
    }

    func testPiglinEarsAndWitchNoseMatchNativeAtRestAndWalking() throws {
        let native = try JSONDecoder().decode(
            Native.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeHumanoidIdle.json")))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.samples.count, 70)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var comparisons = 0
        for sample in native.samples {
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[sample.kind]).layer])
            let chosen = entity(sample.kind, holding: sample.holding)
            let saved = chosen.data
            for (path, value) in sample.parts {
                let name = try XCTUnwrap(path.split(separator: "/").last.map(String.init))
                let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: saved))
                let rest = try XCTUnwrap(native.rest[sample.kind]?[path])
                let expected = anchor * EntityPartTransform.local(rest).inverse * EntityPartTransform.local(value)
                let motion = try XCTUnwrap(ArticulatedModel.motion(root, name: name, data: saved))
                XCTAssertTrue(motion.valid)
                let transform = EntityMotion.sample(motion, at: sample.seconds, clip: sample.walk ? .walk : .idle)
                let actual = transform.matrix * anchor
                for column in 0..<4 {
                    for row in 0..<4 {
                        XCTAssertEqual(
                            actual[column][row], expected[column][row], accuracy: 0.001, "\(sample.kind)/\(path) at \(sample.seconds), walk \(sample.walk)")
                    }
                }
                XCTAssertEqual(EntityMotion.sample(motion, at: sample.seconds, clip: .still), .identity)
                comparisons += 1
            }
            XCTAssertEqual(chosen.data, saved)
        }
        XCTAssertEqual(comparisons, 112)
    }

    func testWitchTickClockAndMainHandSchemasKeepSavedPoseAndUnknownData() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures["witch"]).layer])
        let empty = entity("witch")
        let holding = entity("witch", holding: true)
        let restMotion = try XCTUnwrap(ArticulatedModel.motion(root, name: "nose", data: empty.data))
        let heldMotion = try XCTUnwrap(ArticulatedModel.motion(root, name: "nose", data: holding.data))
        XCTAssertEqual(EntityMotion.sample(restMotion, at: 0), EntityMotion.sample(restMotion, at: 0.025))
        XCTAssertNotEqual(EntityMotion.sample(restMotion, at: 0), EntityMotion.sample(restMotion, at: 0.05))
        XCTAssertNotEqual(EntityMotion.sample(restMotion, at: 1), EntityMotion.sample(heldMotion, at: 1))
        XCTAssertEqual(ArticulatedModel.faces(root, data: empty.data), ArticulatedModel.faces(root, data: holding.data))
        let stack = NBT.compound(["id": .string("minecraft:potion"), "Count": .byte(1), "Foreign": .long(42)])
        for key in ["HandItems", "hand_items", "Equipment"] {
            let chosen = entity("witch", extra: [key: .list(type: 10, [stack])])
            XCTAssertEqual(ArticulatedModel.motion(root, name: "nose", data: chosen.data), heldMotion, key)
        }
        let modern = entity("witch", extra: ["equipment": .compound(["mainhand": stack])])
        XCTAssertEqual(ArticulatedModel.motion(root, name: "nose", data: modern.data), heldMotion)
        for fields: [String: NBT] in [
            ["equipment": .compound(["offhand": stack])],
            ["equipment": .compound(["mainhand": .compound(["id": .string("minecraft:air"), "count": .int(1)])])],
            ["HandItems": .list(type: 10, [.compound(["id": .string("minecraft:potion"), "Count": .byte(0)])])],
            ["hand_items": .list(type: 10, [.compound(["id": .string("minecraft:potion"), "count": .int(0)])])],
        ] {
            XCTAssertEqual(ArticulatedModel.motion(root, name: "nose", data: entity("witch", extra: fields).data), restMotion)
        }
        XCTAssertEqual(holding.data["Foreign"], .long(42))
    }

    func testIdleAvailabilityApproximationAndUUIDPhaseStaySpecificToTheNativeKind() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for kind in ["piglin", "piglin_brute", "zombified_piglin", "witch"] {
            let chosen = entity(kind, extra: ["UUID": .ints([1, 2, 3, 4])])
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[kind]).layer])
            let name = kind == "witch" ? "nose" : "left_ear"
            let motion = try XCTUnwrap(ArticulatedModel.motion(root, name: name, data: chosen.data))
            let rebuilt = try XCTUnwrap(ArticulatedModel.motion(root, name: name, data: chosen.data))
            XCTAssertEqual(motion, rebuilt)
            XCTAssertEqual(EntityMotion.sample(motion, at: 10_000), EntityMotion.sample(rebuilt, at: 10_000))
            XCTAssertNotEqual(EntityMotion.sample(motion, at: 0), EntityMotion.sample(motion, at: 1))
            XCTAssertTrue(EntityAnimationClips.available(chosen, models: models).contains(.idle))
            XCTAssertEqual(EntityAnimationClips.approximate(.idle, entity: chosen), kind == "witch")
            XCTAssertFalse(EntityAnimationClips.approximate(.still, entity: chosen))
            XCTAssertEqual(EntityAnimationClips.duration(.idle, entity: chosen, models: models), 10)
            let dead = entity(kind, extra: ["DeathTime": .short(10)])
            XCTAssertEqual(EntityAnimationClips.available(dead, models: models), [.still])
            let foreign = WorldEntity(id: "foreign:" + kind, position: .zero, yaw: 0, data: .compound(["id": .string("foreign:" + kind)]))
            XCTAssertEqual(EntityAnimationClips.available(foreign, models: models), [.still])
            XCTAssertFalse(EntityAnimationClips.approximate(.idle, entity: foreign))
            XCTAssertNil(EntityAnimationClips.approximationNote(entity: foreign))
        }
        XCTAssertTrue(try XCTUnwrap(EntityAnimationClips.approximationNote(entity: entity("witch"))).contains("runtime ID"))
        XCTAssertNil(EntityAnimationClips.approximationNote(entity: entity("piglin")))
    }

    private func entity(_ kind: String, holding: Bool = false, extra: [String: NBT] = [:]) -> WorldEntity {
        var fields: [String: NBT] = ["id": .string("minecraft:" + kind), "Foreign": .long(42)]
        if holding { fields["HandItems"] = .list(type: 10, [.compound(["id": .string("minecraft:potion"), "Count": .byte(1)])]) }
        for (key, value) in extra { fields[key] = value }
        return WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 0, data: .compound(fields))
    }
}
