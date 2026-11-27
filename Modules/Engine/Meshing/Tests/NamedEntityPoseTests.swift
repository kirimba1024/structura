import Assets
import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Meshing

final class NamedEntityPoseTests: XCTestCase {
    func testStrictNameComponentsKeepTheirOwnContentAndRawFallbackPolicy() throws {
        let cases: [(String, Bool)] = [
            (#"{"text":"Dinner","extra":[{"text":"bone"}]}"#, true),
            (#"{"text":"Dinner","extra":"bone"}"#, true),
            (#"{"text":"Dinner","extra":{"text":"bone"}}"#, true),
            (#"{"text":"§cDinner","extra":["bone"]}"#, true),
            (#"{"translate":"Dinnerbone"}"#, true),
            (#"{"translate":"Dinnerbone","fallback":"Grumm"}"#, true),
            (#"{"translate":"Dinnerbone","fallback":"Normal"}"#, false),
            (#"{"translate":"unknown.key","fallback":"Dinnerbone"}"#, false),
            (#"{"text":"Dinner","extra":[null,"bone"]}"#, false),
            (#"{"text":"Dinner","extra":[{"score":{"value":"42"}},"bone"]}"#, false),
            (#"["Dinner",false,"bone"]"#, false),
            (#"{"text":"Dinnerbone","extra":null}"#, false),
            (#"{"text":"Dinnerbone","extra":[]}"#, true),
            (#"{"text":"§zDinnerbone"}"#, false),
            (#" "Dinnerbone""#, false),
            ("{broken", false),
        ]
        for (raw, expected) in cases {
            let saved = try entity("cow", name: raw)
            let before = saved.data
            XCTAssertEqual(NamedEntityPose.active(saved.data), expected, raw)
            XCTAssertEqual(saved.data, before)
        }
    }

    func testStrictDepthAndUTF8LimitsIncludeExtraContainersAndPlainNames() throws {
        for depth in [31, 32] {
            let raw = String(repeating: "[", count: depth) + #""Dinnerbone""# + String(repeating: "]", count: depth)
            XCTAssertEqual(NamedEntityPose.active(try entity("cow", name: raw).data), depth == 31)
        }
        for depth in [15, 16] {
            let raw = String(repeating: #"{"text":"","extra":["#, count: depth) + #""Dinnerbone""# + String(repeating: "]}", count: depth)
            XCTAssertEqual(NamedEntityPose.active(try entity("cow", name: raw).data), depth == 15)
        }
        let maximumBytes = 65_536
        let raw = String(repeating: "§r", count: (maximumBytes - "Dinnerbone".utf8.count) / 3) + "Dinnerbone"
        XCTAssertEqual(raw.utf8.count, maximumBytes)
        XCTAssertTrue(NamedEntityPose.active(try entity("cow", name: raw).data))
        XCTAssertFalse(NamedEntityPose.active(try entity("cow", name: raw + "§r").data))
        let prefix = #"{"text":"Dinnerbone","ignored":""#
        let suffix = #""}"#
        let json = prefix + String(repeating: "x", count: maximumBytes - prefix.utf8.count - suffix.utf8.count) + suffix
        XCTAssertEqual(json.utf8.count, maximumBytes)
        XCTAssertTrue(NamedEntityPose.active(try entity("cow", name: json).data))
        XCTAssertFalse(NamedEntityPose.active(try entity("cow", name: json + " ").data))
    }

    private struct Native: Decodable {
        struct Name: Decodable {
            let raw: String
            let inverted: Bool?
        }
        let version: String
        let clientSHA256: String
        let names: [Name]
        let heights: [String: Float]
        let matrices: [String: [Float]]

        private enum CodingKeys: String, CodingKey {
            case version, names, heights, matrices
            case clientSHA256 = "client_sha256"
        }
    }

    func testNamesFormattingAndKnownDimensionsMatchTheNativeClient() throws {
        let native = try reference()
        for sample in native.names {
            let saved = try entity("cow", name: sample.raw)
            XCTAssertEqual(NamedEntityPose.active(saved.data), sample.inverted ?? false, sample.raw)
        }
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var supported = 0
        for kind in models.creatures.keys {
            let saved = try entity(kind, extra: kind == "pufferfish" ? ["PuffState": .int(2)] : [:])
            guard NamedEntityPose.active(saved.data) else { continue }
            supported += 1
            let box = try XCTUnwrap(EntityBounds.box(saved))
            XCTAssertEqual(Float(box.upper.y - box.lower.y), try XCTUnwrap(native.heights[saved.id]), accuracy: 0.000001, kind)
        }
        XCTAssertEqual(supported, 79)
    }

    func testThreeYawsAndFiveHeightScaleProfilesMatchNativeRendererMatrices() throws {
        let native = try reference()
        let profiles: [(String, [String: NBT], Float)] = [
            ("cow", [:], 1), ("cat", [:], 1), ("zombie", [:], 1), ("zombie", ["IsBaby": .byte(1)], 0.5), ("ghast", [:], 4.5),
        ]
        for (index, profile) in profiles.enumerated() {
            for yaw in [0, 90, 237] {
                let saved = try entity(profile.0, yaw: Float(yaw), extra: profile.1)
                let rotation = Float(yaw) * .pi / 180
                let coordinates = EntityAppearance.Placement(c: cos(rotation), s: sin(rotation), scale: profile.2, baseline: 24.016)
                let pose = try XCTUnwrap(NamedEntityPose.transform(saved, baseline: coordinates.baseline, scale: coordinates.scale))
                let expected = try matrix(XCTUnwrap(native.matrices["\(index)-\(yaw)"]))
                for vertex: SIMD3<Float> in [SIMD3(-4, 0, 2), SIMD3(2, 12, -7), SIMD3(3, 24, 4)] {
                    let changed = pose * SIMD4(vertex, 1)
                    let actual = coordinates.point(SIMD3(changed.x, changed.y, changed.z))
                    let native = expected * SIMD4(vertex, 1)
                    let normalized = SIMD3(-native.x, native.y, -native.z)
                    for axis in 0..<3 { XCTAssertEqual(actual[axis], normalized[axis], accuracy: 0.00002, "\(index), \(yaw)") }
                }
            }
        }
    }

    func testSavedHeadPitchUsesTheNativeInvertedSign() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for kind in ["cow", "cat", "zombie", "skeleton", "enderman"] {
            let saved = try entity(kind, pitch: 35)
            let plain = try entity(kind, name: "Normal", pitch: -35)
            let layer = try XCTUnwrap(models.creatures[kind]?.layer)
            let root = try XCTUnwrap(models.parts[layer])
            let actual = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: saved.data))
            let expected = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: plain.data))
            for column in 0..<4 { for row in 0..<4 { XCTAssertEqual(actual[column][row], expected[column][row], accuracy: 0.000001, kind) } }
        }
    }

    func testWorldPreviewExportPickingAndEquipmentKeepTheSameSavedEntity() throws {
        let materials = try TestResources.java1211Materials()
        let equipment: [String: NBT] = [
            "HandItems": .list(type: 10, [.compound(["id": .string("minecraft:stone"), "Count": .byte(1)]), .compound([:])]),
            "ArmorItems": .list(
                type: 10, [.compound([:]), .compound([:]), .compound(["id": .string("minecraft:iron_chestplate"), "Count": .byte(1)]), .compound([:])]),
        ]
        for (kind, extra) in [
            ("cow", [:]), ("zombie", equipment), ("zombie", ["IsBaby": .byte(1)]), ("cat", ["Sitting": .byte(1)]),
            ("enderman", ["carriedBlockState": .compound(["Name": .string("minecraft:stone")])]), ("shulker", ["Peek": .byte(65), "AttachFace": .byte(4)]),
        ] {
            let saved = try entity(kind, yaw: 90, extra: extra)
            let original = try entity(kind, name: "Normal", yaw: 90, extra: extra)
            let before = saved.data
            let world = try packet(saved, materials: materials)
            let regular = try packet(original, materials: materials)
            XCTAssertNotEqual(world.objects.map(\.points), regular.objects.map(\.points), kind)
            XCTAssertEqual(world.objects.map(\.material), regular.objects.map(\.material), kind)
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(saved, materials: materials))
            let preview = try EntityPreview.build(before: saved, after: saved, materials: materials)
            let worldPoints = world.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) } }
            let surfacePoints = mesh.faces.map { Array($0.points) }
            XCTAssertEqual(
                Dictionary(grouping: worldPoints, by: { $0 }).mapValues { $0.count }, Dictionary(grouping: surfacePoints, by: { $0 }).mapValues { $0.count },
                kind)
            XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) }, kind)
            XCTAssertEqual(preview.shape?.faces, shape.faces, kind)
            let face = try XCTUnwrap(shape.faces.first)
            let center = face.reduce(SIMD3<Float>.zero, +) / 4
            let normal = simd_normalize(simd_cross(face[1] - face[0], face[2] - face[0]))
            let origin = center + normal * 0.01
            XCTAssertNotNil(
                shape.intersection(
                    origin: SIMD3(Double(origin.x), Double(origin.y), Double(origin.z)),
                    direction: SIMD3(-Double(normal.x), -Double(normal.y), -Double(normal.z))))
            XCTAssertEqual(saved.data, before)
            XCTAssertEqual(saved.data["UUID"], .ints([1, 2, 3, 4]))
            XCTAssertEqual(saved.data["Foreign"]?["Empty"], .list(type: 4, []))
            XCTAssertEqual(
                try StructureFormat.decode(StructureFormat.encodedRoot(.compound(["entity": saved.data]), format: .nbt), format: .nbt)["entity"], saved.data)
        }
    }

    func testIdleTransformsFollowTheSameSavedRoot() throws {
        let materials = try TestResources.java1211Materials()
        let saved = try entity("zombie", yaw: 23)
        let plain = try entity("zombie", name: "Normal", yaw: 23)
        let posed = try packet(saved, materials: materials, animate: true)
        let regular = try packet(plain, materials: materials, animate: true)
        XCTAssertFalse(posed.motions.isEmpty)
        XCTAssertEqual(posed.motions.count, regular.motions.count)
        XCTAssertEqual(posed.objects.map(\.motionIndex), regular.objects.map(\.motionIndex))
        let angle: Float = 23 * .pi / 180
        let c = cos(angle)
        let s = sin(angle)
        func flipped(_ point: SIMD3<Float>) -> SIMD3<Float> {
            let local = c * (point.x - 0.5) + s * (point.z - 0.5)
            return SIMD3(point.x - 2 * c * local, 2.05 - point.y, point.z - 2 * s * local)
        }
        for (actual, source) in zip(posed.motions, regular.motions) {
            for time in [0.0, 0.25, 5] {
                let point = SIMD3<Float>(0.2, 0.7, -0.4)
                let first = EntityMotion.sample(actual, at: time).point(flipped(point))
                let second = flipped(EntityMotion.sample(source, at: time).point(point))
                for axis in 0..<3 { XCTAssertEqual(first[axis], second[axis], accuracy: 0.00001) }
            }
            XCTAssertTrue(actual.valid)
        }
    }

    func testUnknownNamesNamespacesSpecialRenderersAndTransientStatesKeepTheStandingPose() throws {
        for kind in [
            "armor_stand", "ender_dragon", "squid", "glow_squid", "player", "unknown",
        ] {
            XCTAssertFalse(NamedEntityPose.active(try entity(kind).data), kind)
        }
        var fields = try entity("cow").data
        if case .compound(var values) = fields {
            values["id"] = .string("custom:cow")
            fields = .compound(values)
        }
        XCTAssertFalse(NamedEntityPose.active(fields))
        for extra: [String: NBT] in [
            ["DeathTime": .short(1)], ["SleepingX": .int(0), "SleepingY": .int(0), "SleepingZ": .int(0)], ["CustomName": .int(1)],
            ["CustomName": .string(String(repeating: "x", count: 65_537))],
        ] {
            XCTAssertFalse(NamedEntityPose.active(try entity("cow", extra: extra).data))
        }
    }

    private func reference() throws -> Native {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeNamedPose", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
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

    private func packet(_ saved: WorldEntity, materials: MaterialLibrary, animate: Bool = false) throws -> TerrainPacket {
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        return try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column, animate: animate)
    }

    private func entity(_ kind: String, name: String = "\"Dinnerbone\"", yaw: Float = 0, pitch: Float = 0, extra: [String: NBT] = [:]) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "CustomName": .string(name), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        fields.merge(extra) { _, last in last }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
