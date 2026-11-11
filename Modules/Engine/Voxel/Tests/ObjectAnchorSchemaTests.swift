import Formats
import Voxel
import WorldModel
import XCTest

final class ObjectAnchorSchemaTests: XCTestCase {
    private func entity(_ id: String = "minecraft:bee", fields: [String: NBT] = [:]) -> NBT {
        .compound(
            fields.merging(["id": .string(id), "Pos": .list(type: 6, [.double(1.25), .double(2.5), .double(3.75)]), "Foreign": .list(type: 4, [])]) { a, _ in a
            })
    }

    func testVersionedReferencesMoveOnlyWithStructuresAndKeepTheirTypes() throws {
        let pairs = [
            ("HivePos", "hive_pos"), ("FlowerPos", "flower_pos"), ("BeamTarget", "beam_target"),
            ("ExitPortal", "exit_portal"), ("WanderTarget", "wander_target"), ("PatrolTarget", "patrol_target"),
        ]
        for version in [3700, 3837, 3955, 4325] {
            for (old, new) in pairs {
                let key = version < 3837 ? old : new
                let point: NBT = version < 3837 ? .compound(["X": .short(5), "Y": .int(6), "Z": .long(7), "Foreign": .string("keep")]) : .ints([5, 6, 7])
                let original = entity(fields: [key: point])
                let local = try EntityTree.translated([original], by: SIMD3(-10, -20, -30), dataVersion: version)[0]
                let moved = try EntityTree.translated([local], by: SIMD3(12, 23, 34), dataVersion: version)[0]
                if version < 3837 {
                    XCTAssertEqual(moved[key]?["X"], .short(7))
                    XCTAssertEqual(moved[key]?["Y"], .int(9))
                    XCTAssertEqual(moved[key]?["Z"], .long(11))
                    XCTAssertEqual(moved[key]?["Foreign"], .string("keep"))
                } else {
                    XCTAssertEqual(moved[key], .ints([7, 9, 11]))
                }
                XCTAssertEqual(moved["Foreign"], original["Foreign"])
                let single = try EntityTree.translated([original], by: SIMD3(0.125, 0.25, 0.375), dataVersion: version, scope: .entity)[0]
                XCTAssertEqual(single[key], point)
                XCTAssertEqual(try EntityTree.position(single), SIMD3(1.375, 2.75, 4.125))
                var pose = EntityPose(try WorldEntity.read(.list(type: 10, [original]), dataVersion: version)[0])
                pose.position += SIMD3(0.125, 0.25, 0.375)
                XCTAssertEqual(
                    try EntityTransform.applying(pose, to: WorldEntity.read(.list(type: 10, [original]), dataVersion: version)[0], dataVersion: version).data[
                        key], point)
            }
        }
    }

    func testSingleLeashedMobLeavesKnotAndMalformedForeignAnchorsAlone() throws {
        for (version, key) in [(3700, "Leash"), (3955, "leash")] {
            for leash: NBT in [.compound(["X": .int(8), "Y": .int(9), "Z": .int(10)]), .ints([1, 2, 3, 4])] {
                let original = entity("minecraft:horse", fields: [key: leash, "TileX": .string("foreign")])
                let moved = try EntityTree.translated([original], by: SIMD3(0.2, 0.3, 0.4), dataVersion: version, scope: .entity)[0]
                XCTAssertEqual(moved[key], leash)
                XCTAssertEqual(moved["TileX"], original["TileX"])
            }
        }
    }

    func testEntityCoordinateIntentSurvivesClipboardCopiesAndOldEncodedValuesRemainStructures() throws {
        let root = entity(fields: ["hive_pos": .ints([5, 6, 7])])
        for scope: ObjectAnchors.Scope in [.entity, .structure] {
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(4, 4, 4), palette: [.air], indices: Array(repeating: .max, count: 64), objects: [], entities: [root],
                entityScope: scope)
            XCTAssertEqual(try value.compactingPalette().anchorScope, scope)
            XCTAssertEqual(try value.transformed(BlockTransform(axis: .y, mirror: false)).anchorScope, scope)
            let encoded = try JSONEncoder().encode(value)
            XCTAssertEqual(try JSONDecoder().decode(BlockClipboard.self, from: encoded).anchorScope, scope)
            var old = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            old["entityScope"] = nil
            let decoded = try JSONDecoder().decode(BlockClipboard.self, from: JSONSerialization.data(withJSONObject: old))
            XCTAssertEqual(decoded.anchorScope, .structure)
            let columns = try ClipboardColumns.build(value, at: .init(x: 8, y: 8, z: 8))
            let placed = try XCTUnwrap(columns.values.first?.entities.first)
            XCTAssertEqual(placed.data["hive_pos"], scope == .entity ? .ints([5, 6, 7]) : .ints([13, 14, 15]))
        }
    }

    func testAttachedEntitiesQuantizeTheirOwnAnchorWithoutMovingExternalReferences() throws {
        for version in [3955, 4325] {
            for id in ["minecraft:painting", "minecraft:item_frame", "minecraft:glow_item_frame", "minecraft:leash_knot"] {
                var fields: [String: NBT] = ["Facing": .byte(3), "leash": .ints([8, 9, 10])]
                if version < 4325 {
                    fields.merge(["TileX": .int(1), "TileY": .short(2), "TileZ": .long(3)]) { a, _ in a }
                } else {
                    fields["block_pos"] = .ints([1, 2, 3])
                }
                let original = entity(id, fields: fields)
                let moved = try EntityTree.translated([original], by: SIMD3(1.4, -2.7, 0.2), dataVersion: version, scope: .entity)[0]
                XCTAssertEqual(try ObjectAnchors.ownPosition(in: moved, dataVersion: version), BlockPosition(x: 2, y: -1, z: 3))
                XCTAssertEqual(moved["leash"], original["leash"])
                let before = try EntityTree.position(original, dataVersion: version)
                let after = try EntityTree.position(moved, dataVersion: version)
                XCTAssertEqual(after - before, SIMD3(1, -3, 0))
            }
        }
        let modern = entity("minecraft:item_frame", fields: ["block_pos": .ints([1, 2, 3]), "TileX": .string("foreign")])
        let moved = try EntityTree.translated([modern], by: SIMD3(1.2, 0, 0), scope: .entity)[0]
        XCTAssertEqual(moved["block_pos"], .ints([2, 2, 3]))
        XCTAssertEqual(moved["TileX"], modern["TileX"])
    }

    func testBlockEntityAndEntityReferencesShareCapturePasteAndRotationRules() throws {
        let object = BlockEntity(
            position: BlockPosition(x: 2, y: 3, z: 4), data: .compound(["id": .string("minecraft:end_gateway"), "exit_portal": .ints([8, 9, 10])]))
        let local = try object.translated(by: BlockPosition(x: -2, y: -3, z: -4), dataVersion: 3955)
        let moved = try local.translated(by: BlockPosition(x: 12, y: 13, z: 14), dataVersion: 3955)
        XCTAssertEqual(moved.data["exit_portal"], .ints([18, 19, 20]))
        let original = entity(fields: ["hive_pos": .ints([5, 6, 7])])
        let transform = BlockTransform(axis: .y, mirror: false)
        var value = original
        for _ in 0..<4 { value = try transform.entity(value, size: SIMD3(16, 16, 16), dataVersion: 3955) }
        XCTAssertEqual(value, original)
        let single = try transform.entity(original, size: SIMD3(16, 16, 16), dataVersion: 3955, scope: .entity)
        XCTAssertEqual(single["hive_pos"], original["hive_pos"])
        XCTAssertThrowsError(try EntityTree.translated([entity(fields: ["hive_pos": .ints([1, 2])])], by: SIMD3(1, 0, 0), dataVersion: 3955))
        XCTAssertEqual(try ObjectAnchors.map(.compound(["HivePos": .string("foreign")]), dataVersion: 3955) { $0 }, .compound(["HivePos": .string("foreign")]))
    }

    func testAttachedFacingDrivesPoseAndEveryRepresentableQuarterTurnRoundTrips() throws {
        for id in ["minecraft:painting", "minecraft:item_frame", "minecraft:glow_item_frame"] {
            for facing in (id == "minecraft:painting" ? 2...5 : 0...5) {
                for roll in 0..<8 {
                    let original = entity(
                        id,
                        fields: [
                            "Facing": .byte(Int8(facing)), "ItemRotation": .byte(Int8(roll)), "TileX": .int(1), "TileY": .int(2), "TileZ": .int(3),
                            "Rotation": .list(type: 5, [.float(42), .float(17)]),
                        ])
                    let source = try WorldEntity.read(.list(type: 10, [original]), dataVersion: 3955)[0]
                    let attachment = try XCTUnwrap(EntityAttachment.read(original, dataVersion: 3955))
                    XCTAssertEqual(EntityPose(source).yaw, attachment.angles.x)
                    XCTAssertEqual(EntityPose(source).pitch, attachment.angles.y)
                    for axis in attachment.axes {
                        var current = source
                        for _ in 0..<4 {
                            current = try EntityTransform.turned(
                                current, dataVersion: 3955, attachmentPixels: SIMD2(32, 32), vector: BlockTransform(axis: axis, mirror: false).vector)
                        }
                        XCTAssertEqual(current.data["Facing"], original["Facing"])
                        XCTAssertEqual(current.data["ItemRotation"], original["ItemRotation"])
                        XCTAssertEqual(current.data["Foreign"], original["Foreign"])
                        XCTAssertEqual(try ObjectAnchors.ownPosition(in: current.data), attachment.anchor)
                    }
                }
            }
        }
    }
}
