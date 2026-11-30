import Assets
import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Meshing

final class RendererScaleTests: XCTestCase {
    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha256 = "client_sha256"
            case types
            case failures
        }

        struct Renderer: Decodable {
            let renderer: String
            let overridesScale: Bool
            let scale: [String: [Float]]
        }
        let version: String
        let clientSha256: String
        let types: [String: Renderer]
        let failures: [String: String]
    }

    func testEveryLivingCreatureUsesTheNativeRendererScaleStage() throws {
        let native = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var checked = 0
        var mismatched: [String] = []
        for kind in models.creatures.keys.sorted() where !["ender_dragon", "squid", "glow_squid"].contains(kind) {
            let record = try XCTUnwrap(native.types["minecraft:" + kind] ?? native.types["minecraft:\(kind)#wide"], kind)
            for (variant, values) in record.scale.sorted(by: { $0.key < $1.key }) {
                let saved = try entity(kind, variant: variant)
                let appearance = try XCTUnwrap(EntityAppearance(saved, models: models), kind)
                let stage = try matrix(values)
                var matches = true
                for yaw: Float in kind == "shulker" ? [0] : [0, 90, 237] {
                    let coordinates = appearance.placement(yaw: yaw)
                    var transform = matrix_identity_float4x4
                    transform.columns.3 = SIMD4(appearance.offset, 1)
                    let rootYaw: Float = kind == "shulker" ? 0 : 180 - yaw
                    let expected = rotation(rootYaw) * flip * stage * lift * unit
                    for vertex: SIMD3<Float> in [SIMD3(-4, 0, 2), SIMD3(2, 12, -7), SIMD3(3, 24, 4)] {
                        let changed = transform * SIMD4(vertex, 1)
                        let actual = coordinates.point(SIMD3(changed.x, changed.y, changed.z))
                        let point = expected * SIMD4(vertex, 1)
                        let nativePoint = SIMD3(point.x, point.y, point.z)
                        let tolerance = 0.00002 * max(1, abs(stage.columns.1.y))
                        if (0..<3).contains(where: { abs(actual[$0] - nativePoint[$0]) > tolerance }) { matches = false }
                    }
                }
                if !matches { mismatched.append("\(kind) \(variant)") }
                checked += 1
            }
        }
        XCTAssertEqual(mismatched, [])
        XCTAssertEqual(checked, 95)
    }

    func testWorldPreviewPickingAndExportShareTheNativeScaleAndKeepSavedData() throws {
        let materials = try TestResources.java1211Materials()
        for (kind, extra) in [
            ("villager", [:]), ("villager", ["Age": NBT.int(-1)]), ("cat", [:]), ("horse", [:]), ("polar_bear", [:]), ("wither", ["Invul": .int(110)]),
            ("phantom", ["Size": .int(5)]), ("slime", ["Size": .int(3)]),
            ("slime", ["Size": .int(3), "IsBaby": .byte(1)]), ("pufferfish", ["PuffState": .int(1), "Age": .int(-100)]),
        ] as [(String, [String: NBT])] {
            let saved = try entity(kind, yaw: 37, extra: extra)
            let before = saved.data
            let world = try packet(saved, materials: materials)
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(saved, materials: materials), kind)
            let preview = try EntityPreview.build(before: saved, after: saved, materials: materials)
            let worldPoints = world.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) } }
            let surfacePoints = mesh.faces.map { Array($0.points) }
            XCTAssertFalse(worldPoints.isEmpty, kind)
            XCTAssertEqual(faces(worldPoints), faces(surfacePoints), kind)
            XCTAssertEqual(shape.faces, surfacePoints, kind)
            XCTAssertEqual(faces(try XCTUnwrap(preview.shape).faces), faces(shape.faces), kind)
            let export = try SurfaceMesh.build(
                BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [0], objects: [], entities: [saved.data]),
                materials: materials)
            XCTAssertEqual(
                Dictionary(grouping: export.faces.map { Array($0.points) }, by: { $0 }).mapValues { $0.count },
                Dictionary(grouping: worldPoints, by: { $0 }).mapValues { $0.count }, kind)
            XCTAssertEqual(saved.data, before, kind)
            XCTAssertEqual(saved.data["UUID"], .ints([1, 2, 3, 4]), kind)
            XCTAssertEqual(saved.data["Foreign"]?["Empty"], .list(type: 4, []), kind)
        }
    }

    func testVillagerHeightFollowsTheNativeRendererScale() throws {
        let materials = try TestResources.java1211Materials()
        let adult = try XCTUnwrap(SurfaceMesh.build(entity: entity("villager"), materials: materials).bounds)
        let baby = try XCTUnwrap(SurfaceMesh.build(entity: entity("villager", extra: ["Age": .int(-1)]), materials: materials).bounds)
        XCTAssertEqual(adult.upper.y - adult.lower.y, (24 + 10.51) / 16 * 0.9375, accuracy: 0.0001)
        XCTAssertEqual(baby.upper.y - baby.lower.y, (24 + 10.51) / 16 * 0.46875, accuracy: 0.0001)
    }

    func testRendererScaledBabiesAreExactWhileMissingBabyModelsStayApproximate() throws {
        let materials = try TestResources.java1211Materials()
        for kind in ["villager", "strider"] {
            XCTAssertFalse(
                try packet(entity(kind, extra: ["Age": .int(-1)]), materials: materials).approximateStates.contains("Baby proportions: minecraft:" + kind), kind
            )
        }
        XCTAssertTrue(
            try packet(entity("skeleton_horse", extra: ["Age": .int(-1)]), materials: materials).approximateStates.contains(
                "Baby proportions: minecraft:skeleton_horse"))
    }

    func testForeignBabyFieldsDoNotShrinkKindsWithoutABabyForm() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for kind in ["skeleton", "bat", "pufferfish", "slime", "magma_cube", "phantom", "wither", "armor_stand"] {
            let adult = try entity(kind)
            let appearance = try XCTUnwrap(EntityAppearance(adult, models: models), kind)
            let bounds = try XCTUnwrap(EntityBounds.box(adult), kind)
            let mesh = try SurfaceMesh.build(entity: adult, materials: materials)
            for field: [String: NBT] in [["IsBaby": .byte(1)], ["is_baby": .byte(1)], ["Age": .int(-100)], ["age": .int(-100)]] {
                let saved = try entity(kind, extra: field)
                let bytes = try NBTWriter.encode(saved.data)
                let actual = try XCTUnwrap(EntityAppearance(saved, models: models), kind)
                XCTAssertFalse(actual.baby, kind)
                XCTAssertFalse(actual.approximateBaby, kind)
                XCTAssertEqual(actual.layer, appearance.layer, kind)
                XCTAssertEqual(actual.scale, appearance.scale, kind)
                let actualBounds = try XCTUnwrap(EntityBounds.box(saved), kind)
                XCTAssertEqual(actualBounds.lower, bounds.lower, kind)
                XCTAssertEqual(actualBounds.upper, bounds.upper, kind)
                XCTAssertEqual(EntityBounds.standingEyeHeight(saved), EntityBounds.standingEyeHeight(adult), kind)
                XCTAssertEqual(
                    try SurfaceMesh.build(entity: saved, materials: materials).faces.map { Array($0.points) }, mesh.faces.map { Array($0.points) }, kind)
                XCTAssertEqual(try NBTWriter.encode(saved.data), bytes, kind)
            }
        }
    }

    func testSharedBabyReaderUsesTheExplicitEntityIdentityAndKeepsSupportedAliases() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for (kind, field): (String, [String: NBT]) in [
            ("cow", ["Age": .int(-100)]), ("cow", ["age": .int(-100)]),
            ("zombie", ["IsBaby": .byte(1)]), ("zombie", ["is_baby": .byte(1)]),
        ] {
            let saved = WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 0, data: .compound(field))
            XCTAssertTrue(EntityBounds.isBaby(saved.data, identifier: saved.id), kind)
            XCTAssertTrue(try XCTUnwrap(EntityAppearance(saved, models: models)).baby, kind)
            XCTAssertFalse(EntityBounds.isBaby(saved.data, identifier: "example:" + kind), kind)
        }
    }

    private func faces(_ values: [[SIMD3<Float>]]) -> [[SIMD3<Float>]: Int] {
        Dictionary(grouping: values.map { $0.map { ($0 * 4096).rounded(.toNearestOrAwayFromZero) } }, by: { $0 }).mapValues { $0.count }
    }

    private let flip = simd_float4x4(diagonal: SIMD4(-1, -1, 1, 1))
    private let unit = simd_float4x4(diagonal: SIMD4(0.0625, 0.0625, 0.0625, 1))
    private var lift: simd_float4x4 {
        var result = matrix_identity_float4x4
        result.columns.3.y = -1.501
        return result
    }
    private func rotation(_ degrees: Float) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0))) }

    private func reference() throws -> Native {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeRendererScales", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSha256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.failures, [:])
        XCTAssertEqual(native.types.count, 84)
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

    private func packet(_ saved: WorldEntity, materials: MaterialLibrary) throws -> TerrainPacket {
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        return try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
    }

    private func entity(_ kind: String, variant: String) throws -> WorldEntity {
        let value = Int32(variant.split(separator: "-").last.flatMap { Int32($0) } ?? 0)
        switch (kind, variant) {
        case (_, "baby"): return try entity(kind, extra: ["Age": .int(-1)])
        case ("wither", _): return try entity(kind, extra: ["Invul": .int(value)])
        case ("phantom", _): return try entity(kind, extra: ["Size": .int(value)])
        case ("slime", _), ("magma_cube", _): return try entity(kind, extra: ["Size": .int(value - 1)])
        default: return try entity(kind)
        }
    }

    private func entity(_ kind: String, yaw: Float = 0, extra: [String: NBT] = [:]) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Rotation": .list(type: 5, [.float(yaw), .float(0)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        fields.merge(extra) { _, last in last }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
