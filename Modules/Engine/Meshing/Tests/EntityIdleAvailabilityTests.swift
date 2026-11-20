import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class EntityIdleAvailabilityTests: XCTestCase {
    func testEveryNativeCreatureOffersIdleExactlyWhenItsVisibleGeometryMoves() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(models.creatures.count, 84)
        var moving: [String] = []
        for (kind, creature) in models.creatures.sorted(by: { $0.key < $1.key }) {
            let root = try XCTUnwrap(models.parts[creature.layer])
            let entity = entity(kind)
            let saved = entity.data
            let faces = ArticulatedModel.geometry(root, data: saved, animate: true, animations: models.animations[kind] ?? [:])
            let moves = changes(faces)
            let available = EntityAnimationClips.available(entity, models: models)
            XCTAssertEqual(moves, available.contains(.idle), kind)
            XCTAssertEqual(faces.contains { $0.motion?.hasIdleAnimation == true }, available.contains(.idle), kind)
            for motion in Set(faces.compactMap(\.motion)) where motion.visibleAtRest {
                XCTAssertEqual(EntityMotion.sample(motion, at: 5, clip: .still), .identity, kind)
            }
            if moves { moving.append(kind) }
            XCTAssertEqual(entity.data, saved)
        }
        XCTAssertEqual(moving.count, 35)
        for state: [String: NBT] in [["Sleeping": .byte(1)], ["Crouching": .byte(1)], ["Sleeping": .byte(1), "Crouching": .byte(1)]] {
            for baby in [false, true] {
                let fox = entity("fox", extra: state.merging(["Age": .int(baby ? -100 : 0)]) { _, value in value })
                let root = try XCTUnwrap(models.parts[baby ? "FOX_BABY" : "FOX"])
                let faces = ArticulatedModel.geometry(root, data: fox.data, animate: true)
                XCTAssertTrue(changes(faces))
                XCTAssertTrue(EntityAnimationClips.available(fox, models: models).contains(.idle))
            }
        }
        let data = try JSONSerialization.data(
            withJSONObject: [
                "ordinary_pose_idle": moving, "ordinary_pose_still_count": 84 - moving.count,
                "pose_gated_idle": ["fox:Sleeping", "fox:Crouching", "fox:Sleeping+Crouching"], "pose_gated_ages": ["adult", "baby"],
            ], options: [.sortedKeys])
        print("STRUCTURA_IDLE_AVAILABILITY=" + String(decoding: data, as: UTF8.self))
    }

    func testSavedDeathAndBothBedPositionSchemasDisableAllCreatureClipsAndMotion() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var checked = 0
        for (kind, creature) in models.creatures {
            let root = try XCTUnwrap(models.parts[creature.layer])
            for state: [String: NBT] in [
                ["DeathTime": .short(1)], ["sleeping_pos": .ints([0, 64, 0])],
                ["SleepingX": .int(0), "SleepingY": .int(64), "SleepingZ": .int(0)],
            ] {
                var fields = state
                if kind == "fox" { fields.merge(["Sleeping": .byte(1), "Crouching": .byte(1)]) { _, value in value } }
                let saved = entity(kind, extra: fields)
                let encoded = try NBTWriter.encode(saved.data)
                XCTAssertEqual(EntityAnimationClips.available(saved, models: models), [.still], kind)
                let faces = ArticulatedModel.geometry(root, data: saved.data, animate: true, animations: models.animations[kind] ?? [:])
                XCTAssertTrue(faces.allSatisfy { $0.motion == nil }, kind)
                XCTAssertEqual(try NBTWriter.encode(saved.data), encoded)
                checked += 1
            }
        }
        XCTAssertEqual(checked, 252)
        print("STRUCTURA_IDLE_FROZEN_STATES=\(checked)")
    }

    private func changes(_ faces: [ArticulatedModel.Face]) -> Bool {
        faces.contains { face in
            guard let motion = face.motion else { return false }
            let first = EntityMotion.sample(motion, at: 0)
            return [0.25, 1, 5].contains { seconds in
                let later = EntityMotion.sample(motion, at: seconds)
                return face.vertices.contains { vertex in
                    let point = SIMD3(vertex[0], vertex[1], vertex[2])
                    return simd_distance(first.point(point), later.point(point)) > 0.00001
                }
            }
        }
    }

    private func entity(_ kind: String, extra: [String: NBT] = [:]) -> WorldEntity {
        var fields: [String: NBT] = ["id": .string("minecraft:" + kind), "Foreign": .long(42)]
        for (key, value) in extra { fields[key] = value }
        return WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 0, data: .compound(fields))
    }
}
