import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class SquidIdleTests: XCTestCase {
    private struct Native: Decodable {
        struct Sample: Decodable {
            let layer: String
            let seconds: Double
            let angle: Float
            let parts: [String: [Float]]
        }
        let version: String
        let samples: [Sample]
    }

    func testApproximateClockUsesNativeTentaclePosesAndKeepsBodyAndSavedDataUnchanged() throws {
        let native = try JSONDecoder().decode(
            Native.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeSquidIdle.json")))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.samples.count, 16)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var comparisons = 0
        for sample in native.samples {
            let kind = sample.layer.lowercased()
            let root = try XCTUnwrap(models.parts[sample.layer])
            let chosen = entity(kind)
            let saved = chosen.data
            let zero = try XCTUnwrap(native.samples.first { $0.layer == sample.layer && $0.seconds == 0 })
            for name in ["body"] + (0..<8).map({ "tentacle\($0)" }) {
                let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: saved))
                let rest = try XCTUnwrap(zero.parts[name])
                let value = try XCTUnwrap(sample.parts[name])
                let expected = anchor * EntityPartTransform.local(rest).inverse * EntityPartTransform.local(value)
                let motion = ArticulatedModel.motion(root, name: name, data: saved)
                let transform = motion.map { EntityMotion.sample($0, at: sample.seconds) } ?? .identity
                let actual = transform.matrix * anchor
                if name.hasPrefix("tentacle") {
                    XCTAssertNotNil(motion)
                    XCTAssertEqual(value[3], sample.angle, accuracy: 0.00001)
                } else {
                    XCTAssertEqual(value, rest)
                    XCTAssertEqual(transform, .identity)
                }
                for point: SIMD4<Float> in [.init(0, 0, 0, 1), .init(2, 8, -3, 1)] {
                    let a = actual * point
                    let b = expected * point
                    for axis in 0..<3 { XCTAssertEqual(a[axis], b[axis], accuracy: 0.003, "\(sample.layer)/\(name) at \(sample.seconds)") }
                }
                comparisons += 1
            }
            XCTAssertEqual(chosen.data, saved)
        }
        XCTAssertEqual(comparisons, 144)
    }

    func testSquidIdleIsExplicitApproximateAndUnavailableForForeignKindsOrSavedDeath() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for kind in ["squid", "glow_squid"] {
            let chosen = entity(kind)
            XCTAssertTrue(EntityAnimationClips.available(chosen, models: models).contains(.idle))
            XCTAssertTrue(EntityAnimationClips.approximate(.idle, entity: chosen))
            XCTAssertFalse(EntityAnimationClips.approximate(.still, entity: chosen))
            XCTAssertEqual(EntityAnimationClips.duration(.idle, entity: chosen, models: models), 2.4, accuracy: 0.000001)
            XCTAssertTrue(EntityAnimationClips.loops(.idle, entity: chosen, models: models))
            let foreign = WorldEntity(id: "foreign:" + kind, position: .zero, yaw: 0, data: chosen.data)
            XCTAssertEqual(EntityAnimationClips.available(foreign, models: models), [.still])
            XCTAssertFalse(EntityAnimationClips.approximate(.idle, entity: foreign))
            let dead = WorldEntity(
                id: chosen.id, position: .zero, yaw: 0, data: .compound(["id": .string(chosen.id), "DeathTime": .short(10)]))
            XCTAssertEqual(EntityAnimationClips.available(dead, models: models), [.still])
        }
        XCTAssertFalse(EntityAnimationClips.approximate(.idle, entity: entity("zombie")))
    }

    func testSquidUUIDPhaseAndStillRemainStableAcrossRebuildsAndLongPlayback() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for kind in ["squid", "glow_squid"] {
            let root = try XCTUnwrap(models.parts[kind.uppercased()])
            let first = entity(kind, uuid: [1, 2, 3, 4])
            let other = entity(kind, uuid: [1, 2, 3, 5])
            let motion = try XCTUnwrap(ArticulatedModel.motion(root, name: "tentacle0", data: first.data))
            let rebuilt = try XCTUnwrap(ArticulatedModel.motion(root, name: "tentacle0", data: first.data))
            let different = try XCTUnwrap(ArticulatedModel.motion(root, name: "tentacle0", data: other.data))
            XCTAssertTrue(motion.valid)
            XCTAssertEqual(motion, rebuilt)
            XCTAssertNotEqual(motion.phaseTicks, different.phaseTicks)
            XCTAssertEqual(EntityMotion.sample(motion, at: 10_000), EntityMotion.sample(rebuilt, at: 10_000))
            XCTAssertEqual(EntityMotion.sample(motion, at: 10_000, clip: .still), .identity)
            let cycle = Set((0..<48).map { EntityMotion.sample(motion, at: Double($0) / 20) })
            XCTAssertGreaterThan(cycle.count, 1)
        }
    }

    private func entity(_ kind: String, uuid: [Int32]? = nil) -> WorldEntity {
        var fields: [String: NBT] = ["id": .string("minecraft:" + kind), "Foreign": .long(42)]
        if let uuid { fields["UUID"] = .ints(uuid) }
        return WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 0, data: .compound(fields))
    }
}
