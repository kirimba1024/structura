import Assets
import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Meshing

final class LivingRootPoseTests: XCTestCase {
    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha256 = "client_sha256"
            case eyeHeights
            case babyEyeHeights
            case facings
            case poses
            case failures
        }

        let version: String
        let clientSha256: String
        let eyeHeights: [String: Float]
        let babyEyeHeights: [String: Float]
        let facings: [String: [Int]]
        let poses: [String: [Float]]
        let failures: [String: String]
    }

    func testStandingEyeHeightsMatchTheNativeClient() throws {
        let native = try reference()
        for (id, eye) in native.eyeHeights {
            let value = try entity(String(id.dropFirst(10)), extra: id == "minecraft:pufferfish" ? ["PuffState": .int(2)] : [:])
            XCTAssertEqual(try XCTUnwrap(EntityBounds.standingEyeHeight(value), id), eye, accuracy: 0.000001, id)
        }
        for (id, eye) in native.babyEyeHeights {
            XCTAssertEqual(
                try XCTUnwrap(EntityBounds.standingEyeHeight(entity(String(id.dropFirst(10)), extra: ["Age": .int(-1)])), id), eye, accuracy: 0.000001, id)
        }
        for kind in LivingRootPose.supported { XCTAssertNotNil(EntityBounds.standingEyeHeight(try entity(kind)), kind) }
        XCTAssertEqual(native.eyeHeights.count, 82)
        XCTAssertEqual(native.babyEyeHeights.count, 33)
        XCTAssertEqual(native.facings, ["north": [0, -1], "south": [0, 1], "west": [-1, 0], "east": [1, 0]])
    }

    func testSleepingPosesMatchTheNativeRenderers() throws {
        let native = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var mismatched: [String] = []
        for (key, values) in native.poses.sorted(by: { $0.key < $1.key }) {
            let parts = key.components(separatedBy: "-yaw-")
            let yaw = try XCTUnwrap(Float(parts[1]))
            let facing = try XCTUnwrap(parts[0].components(separatedBy: "-").last)
            let profile = String(parts[0].dropLast(facing.count + 1))
            let kind = profile.replacingOccurrences(of: "-baby", with: "")
            let saved = try entity(
                kind, yaw: yaw, extra: (profile.hasSuffix("-baby") ? ["Age": .int(-1)] : [:]).merging(sleeping(2, 64, -3)) { _, last in last })
            let appearance = try XCTUnwrap(EntityAppearance(saved, models: models), key)
            let transform = try XCTUnwrap(appearance.modelTransform(saved, bed: facing == "none" ? nil : bed(facing)), key)
            if !matches(transform, coordinates: appearance.placement(yaw: yaw), native: try matrix(values)) { mismatched.append(key) }
        }
        XCTAssertEqual(mismatched, [])
        XCTAssertEqual(native.poses.count, 120)
    }

    func testSleepingPositionFollowsTheSavedFormatsAndNumericTypes() throws {
        XCTAssertEqual(LivingRootPose.sleepingPosition(.compound(["sleeping_pos": .ints([4, -7, 9])])), BlockPosition(x: 4, y: -7, z: 9))
        XCTAssertEqual(LivingRootPose.sleepingPosition(.compound(sleeping(4, -7, 9))), BlockPosition(x: 4, y: -7, z: 9))
        XCTAssertEqual(
            LivingRootPose.sleepingPosition(.compound(["SleepingX": .double(2.7), "SleepingY": .float(-0.5), "SleepingZ": .long(4_294_967_301)])),
            BlockPosition(x: 2, y: -1, z: 5))
        XCTAssertEqual(
            LivingRootPose.sleepingPosition(.compound(["SleepingX": .byte(1), "SleepingY": .short(2), "SleepingZ": .double(.nan)])),
            BlockPosition(x: 1, y: 2, z: 0))
        XCTAssertNil(LivingRootPose.sleepingPosition(.compound(["SleepingX": .int(1), "SleepingY": .int(2)])))
        XCTAssertNil(LivingRootPose.sleepingPosition(.compound(["SleepingX": .int(1), "SleepingY": .int(2), "SleepingZ": .string("3")])))
        XCTAssertNil(LivingRootPose.sleepingPosition(.compound(["sleeping_pos": .ints([1, 2])])))
    }

    func testDeathNamesAndSpecialRenderersKeepTheirOwnBranches() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let sleeper = try entity("villager", yaw: 20, extra: sleeping(0, 64, 0))
        XCTAssertNotNil(LivingRootPose.sleeping(sleeper, bed: nil, body: 20))
        XCTAssertNil(
            LivingRootPose.sleeping(
                try entity("villager", yaw: 20, extra: sleeping(0, 64, 0).merging(["DeathTime": .short(3)]) { _, last in last }), bed: nil, body: 20))
        XCTAssertNotNil(
            LivingRootPose.sleeping(
                try entity("villager", yaw: 20, extra: sleeping(0, 64, 0).merging(["DeathTime": .short(-1)]) { _, last in last }), bed: nil, body: 20))
        XCTAssertFalse(
            NamedEntityPose.active(try entity("villager", extra: ["CustomName": .string("\"Dinnerbone\""), "sleeping_pos": .ints([0, 64, 0])]).data))
        XCTAssertTrue(NamedEntityPose.active(try entity("villager", extra: ["CustomName": .string("\"Dinnerbone\""), "DeathTime": .short(-1)]).data))
        for kind in ["squid", "armor_stand", "player", "custom:villager"] {
            let saved = try entity(kind, yaw: 20, extra: sleeping(0, 64, 0))
            let plain = try entity(kind, yaw: 20)
            XCTAssertNil(LivingRootPose.sleeping(saved, bed: bed("north"), body: 20), kind)
            XCTAssertEqual(
                EntityAppearance(saved, models: models)?.modelTransform(saved, bed: bed("north")),
                EntityAppearance(plain, models: models)?.modelTransform(plain), kind)
        }
        XCTAssertEqual(EntityHeadPose.read(sleeper, models: models), .unavailable(.sleeping))
    }

    func testSleepingHeadKeepsTheSavedPitchAndTheNameInversion() throws {
        let root = try XCTUnwrap(TestResources.java1211Materials().objects?.parts["VILLAGER"])
        func head(_ pitch: Float, _ extra: [String: NBT]) throws -> simd_float4x4 {
            try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: entity("villager", pitch: pitch, extra: extra).data))
        }
        let asleep = sleeping(0, 64, 0)
        let named: [String: NBT] = ["CustomName": .string("\"Dinnerbone\"")]
        XCTAssertNotEqual(try head(30, asleep), try head(0, asleep))
        XCTAssertEqual(try head(30, asleep), try head(30, [:]))
        for state: [String: NBT] in [asleep, ["DeathTime": .short(5)]] {
            let data = try entity("villager", pitch: 30, extra: state.merging(named) { _, last in last }).data
            XCTAssertTrue(NamedEntityPose.upsideDown(data))
            XCTAssertFalse(NamedEntityPose.active(data))
            XCTAssertEqual(try head(30, state.merging(named) { _, last in last }), try head(-30, state))
        }
        XCTAssertTrue(NamedEntityPose.active(try entity("villager", extra: named).data))
    }

    func testBedComesFromTheSleepingCellOfTheSameColumn() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let column = try bedColumn(bed("east"), at: BlockPosition(x: 3, y: 64, z: 5))
        XCTAssertEqual(LivingRootPose.bed(at: BlockPosition(x: 3, y: 64, z: 5), in: column), bed("east"))
        XCTAssertEqual(LivingRootPose.bed(at: BlockPosition(x: 3, y: 65, z: 5), in: column), .air)
        XCTAssertNil(LivingRootPose.bed(at: BlockPosition(x: 19, y: 64, z: 5), in: column))
        XCTAssertNil(LivingRootPose.bed(at: BlockPosition(x: 3, y: 200, z: 5), in: column))
        let saved = try entity("villager", yaw: 33, extra: sleeping(3, 64, 5))
        let appearance = try XCTUnwrap(EntityAppearance(saved, models: models))
        let fallback = appearance.modelTransform(saved)
        for other in [
            BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "custom:red_bed", properties: ["facing": "east"]),
            BlockState(name: "minecraft:red_bed", properties: ["facing": "up"]),
        ] {
            XCTAssertEqual(appearance.modelTransform(saved, bed: other), fallback, other.name)
        }
        XCTAssertNotEqual(appearance.modelTransform(saved, bed: bed("east")), fallback)
    }

    func testWorldPreviewPickingAndExportShareTheBedAlignedPose() throws {
        let materials = try TestResources.java1211Materials()
        for (kind, extra) in [
            ("villager", [:]), ("villager", ["Age": NBT.int(-1)]), ("zombie", ["IsBaby": .byte(1)]), ("spider", [:]),
            ("camel", ["LastPoseTick": .long(1234)]), ("camel", ["LastPoseTick": .long(1234), "Age": .int(-100)]),
            ("pufferfish", ["PuffState": .int(1)]), ("slime", ["Size": .int(3)]), ("magma_cube", ["Size": .int(3)]),
            ("phantom", ["Size": .int(5)]), ("wither", ["Invul": .int(220)]),
        ]
            as [(String, [String: NBT])]
        {
            let point = BlockPosition(x: 3, y: 64, z: 5)
            let saved = try entity(kind, yaw: 41, position: SIMD3(3.5, 64.6875, 5.5), extra: extra.merging(sleeping(3, 64, 5)) { _, last in last })
            let before = saved.data
            var column = try bedColumn(bed("south"), at: point)
            column.entities = [saved]
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let world = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column, cells: [])
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials, bed: bed("south"))
            let shape = try XCTUnwrap(EntityShape.build(saved, materials: materials, bed: bed("south")), kind)
            let preview = try EntityPreview.build(before: saved, after: saved, materials: materials, bed: bed("south"))
            let origin = SIMD3<Float>(Float(point.x), Float(point.y), Float(point.z))
            let worldFaces = world.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) - origin } }
            XCTAssertFalse(worldFaces.isEmpty, kind)
            XCTAssertEqual(faces(worldFaces), faces(mesh.faces.map { Array($0.points) }), kind)
            XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) }, kind)
            XCTAssertEqual(faces(try XCTUnwrap(preview.shape, kind).faces), faces(shape.faces), kind)
            XCTAssertNotEqual(
                faces(mesh.faces.map { Array($0.points) }), faces(try SurfaceMesh.build(entity: saved, materials: materials).faces.map { Array($0.points) }),
                kind)
            if ["villager", "zombie"].contains(kind) {
                let points = world.objects.flatMap {
                    $0.points.map { SIMD3($0.x, $0.y, $0.z) + SIMD3(Float(column.address.x * 16), 0, Float(column.address.z * 16)) }
                }
                XCTAssertTrue(points.allSatisfy { $0.x >= 3 && $0.x <= 4 && $0.z >= 3.95 && $0.z <= 6.05 && $0.y >= 64 && $0.y <= 65.25 }, kind)
            }
            let structure = BlockClipboard(
                dataVersion: 3955, size: SIMD3(4, 65, 6), palette: [.air, bed("south")],
                indices: (0..<(4 * 65 * 6)).map { $0 == 3 + 5 * 4 + 64 * 4 * 6 ? 1 : 0 }, objects: [], entities: [saved.data])
            let bedOnly = BlockClipboard(
                dataVersion: 3955, size: SIMD3(4, 65, 6), palette: [.air, bed("south")], indices: structure.indices, objects: [], entities: [])
            let exported = faces(try SurfaceMesh.build(structure, materials: materials).faces.map { Array($0.points) })
            let blocks = faces(try SurfaceMesh.build(bedOnly, materials: materials).faces.map { Array($0.points) })
            XCTAssertEqual(
                exported.merging(blocks.mapValues { -$0 }, uniquingKeysWith: +).filter { $0.value != 0 },
                faces(world.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) } }), kind)
            XCTAssertEqual(saved.data, before, kind)
            XCTAssertEqual(saved.data["UUID"], .ints([1, 2, 3, 4]), kind)
            XCTAssertEqual(saved.data["Foreign"]?["Empty"], .list(type: 4, []), kind)
        }
    }

    private func matches(_ transform: simd_float4x4, coordinates: EntityAppearance.Placement, native: simd_float4x4) -> Bool {
        [SIMD3<Float>(-4, 0, 2), SIMD3(2, 12, -7), SIMD3(3, 24, 4)].allSatisfy { vertex in
            let changed = transform * SIMD4(vertex, 1)
            let actual = coordinates.point(SIMD3(changed.x, changed.y, changed.z))
            let point = native * SIMD4(vertex, 1)
            return (0..<3).allSatisfy { abs(actual[$0] - point[$0]) <= 0.00005 }
        }
    }

    private func faces(_ values: [[SIMD3<Float>]]) -> [[SIMD3<Float>]: Int] {
        Dictionary(grouping: values.map { $0.map { ($0 * 4096).rounded(.toNearestOrAwayFromZero) } }, by: { $0 }).mapValues { $0.count }
    }

    private func bed(_ facing: String) -> BlockState {
        BlockState(name: "minecraft:red_bed", properties: ["facing": facing, "occupied": "true", "part": "head"])
    }

    private func sleeping(_ x: Int32, _ y: Int32, _ z: Int32) -> [String: NBT] { ["SleepingX": .int(x), "SleepingY": .int(y), "SleepingZ": .int(z)] }

    private func bedColumn(_ state: BlockState, at point: BlockPosition) throws -> ChunkColumn {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        return ChunkColumn(
            address: point.column, dataVersion: 3955, sections: [point.section: SectionPage(y: point.section, palette: [.air, state], indices: indices)],
            sourceBytes: 0, fingerprint: 0)
    }

    private func reference() throws -> Native {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeSleepingPose", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSha256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.failures, [:])
        return native
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count, 16)
        return simd_float4x4(
            columns: (
                SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
                SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15])
            ))
    }

    private func entity(_ kind: String, yaw: Float = 0, pitch: Float = 0, position: SIMD3<Double> = SIMD3(0.5, 64, 0.5), extra: [String: NBT] = [:]) throws
        -> WorldEntity
    {
        var fields: [String: NBT] = [
            "id": .string(kind.contains(":") ? kind : "minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(position.x), .double(position.y), .double(position.z)]), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        fields.merge(extra) { _, last in last }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
