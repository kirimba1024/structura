import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class EntityIdleAvailabilityTests: XCTestCase {
    private struct NativeWalk: Decodable {
        struct Profile: Decodable {
            let sitting: Bool
            let baby: Bool
            let pitch: Float
        }
        struct Sample: Decodable {
            let profile: String
            let seconds: Double
            let walk: Bool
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

    func testForeignRestFieldsDoNotChangeAnotherNativeKindsAvailableClips() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for kind in models.creatures.keys.sorted() {
            let before = EntityAnimationClips.available(entity(kind), models: models)
            for key in ["Sitting", "Sleeping", "Crouching"] {
                if kind == "fox" || key == "Sitting" && ["wolf", "cat", "parrot"].contains(kind) { continue }
                let value = entity(kind, extra: [key: .byte(1)])
                let bytes = try NBTWriter.encode(value.data)
                XCTAssertEqual(EntityAnimationClips.available(value, models: models), before, "\(kind):\(key)")
                XCTAssertEqual(try NBTWriter.encode(value.data), bytes)
            }
        }
        for (kind, fields) in [
            ("wolf", ["Sitting": NBT.byte(1)]), ("cat", ["Sitting": .byte(1)]),
            ("fox", ["Sitting": .byte(1)]), ("fox", ["Sleeping": .byte(1)]), ("fox", ["Crouching": .byte(1)]),
        ] {
            let before = EntityAnimationClips.available(entity(kind), models: models)
            XCTAssertTrue(before.contains(.walk), kind)
            let idle = kind == "fox" && (fields["Sleeping"] != nil || fields["Crouching"] != nil)
            let expected: [EntityAnimationID] = [.still] + (idle ? [.idle] : []) + [.hurt, .death]
            XCTAssertEqual(EntityAnimationClips.available(entity(kind, extra: fields), models: models), expected, kind)
        }
    }

    func testCamelKeepsTheKeyframeWalkThatChangesBothNativeStandingAndSittingModels() throws {
        let native = try JSONDecoder().decode(
            NativeWalk.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeCamelWalk.json")))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.profiles.count, 12)
        XCTAssertEqual(native.samples.count, 96)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for (key, profile) in native.profiles {
            let value = entity(
                "camel",
                extra: [
                    "LastPoseTick": .long(profile.sitting ? -1234 : 1234), "Age": .int(profile.baby ? -100 : 0),
                    "Rotation": .list(type: 5, [.float(0), .float(profile.pitch)]),
                ])
            let bytes = try NBTWriter.encode(value.data)
            XCTAssertTrue(EntityAnimationClips.available(value, models: models).contains(.walk), key)
            for time in [0.0, 0.25, 1, 5] {
                let pair = native.samples.filter { $0.profile == key && $0.seconds == time }
                XCTAssertEqual(pair.count, 2, key)
                let restInput = try XCTUnwrap(pair.first { !$0.walk })
                let walkingInput = try XCTUnwrap(pair.first { $0.walk })
                XCTAssertNotEqual(restInput.parts, walkingInput.parts, "\(key) at \(time)")
            }
            XCTAssertEqual(try NBTWriter.encode(value.data), bytes)
        }
    }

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
