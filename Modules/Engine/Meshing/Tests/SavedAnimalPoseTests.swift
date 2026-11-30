import Assets
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class SavedAnimalPoseTests: XCTestCase {
    private let poses = [
        ("cat", "Sitting"), ("parrot", "Sitting"), ("fox", "Sitting"), ("fox", "Sleeping"), ("fox", "Crouching"), ("bat", "BatFlags"),
        ("enderman", "carriedBlockState"),
    ]
    private struct NativePart: Decodable {
        let transform: [Float]
        let visible: Bool
        let children: [String: NativePart]
    }
    private struct Fixture: Decodable {
        let version: String
        let clientSHA256: String
        let batFlyingMilliseconds: Int
        let poses: [String: NativePart]
        private enum CodingKeys: String, CodingKey {
            case version, poses
            case clientSHA256 = "client_sha256"
            case batFlyingMilliseconds = "bat_flying_milliseconds"
        }
    }

    func testSavedPosesMatchNative1211TransformsAndVisibilityForAdultsAndBabies() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeSavedAnimalPoses", withExtension: "json", subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertEqual(fixture.version, "1.21.1")
        XCTAssertEqual(fixture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(fixture.poses.count, 16)
        XCTAssertEqual(fixture.batFlyingMilliseconds, 83)
        let variants: [(String, String, NBT)] = poses.map { ($0.0, $0.1, .byte(1)) } + [("bat", "BatFlags", .byte(0)), ("parrot", "Sitting", .byte(0))]
        for (kind, flag, value) in variants {
            for age in kind == "cat" || kind == "fox" ? [0, -24000] : [0] {
                let data = try entity(kind, flag: flag, value: value, age: age).data
                let layer = kind.uppercased() + (age == 0 ? "" : "_BABY")
                let root = try XCTUnwrap(models.parts[layer])
                let key =
                    kind == "enderman"
                    ? "enderman-carrying"
                    : kind == "bat"
                        ? (value.integer == 0 ? "bat-flying" : "bat-resting")
                        : kind == "fox"
                            ? "fox-\(age == 0 ? "adult" : "baby")-\(flag == "Sitting" ? 1 : flag == "Sleeping" ? 2 : 3)"
                            : kind + (value.integer == 0 ? "-standing" : "-sitting")
                let native = try XCTUnwrap(fixture.poses[key])
                var parts: [String: NativePart] = [:]
                func collect(_ part: NativePart) {
                    for (name, child) in part.children {
                        parts[name] = child
                        collect(child)
                    }
                }
                collect(native)
                func expected(_ part: ModelPart, name: String) -> ModelPart {
                    let reference = parts[name]
                    return ModelPart(
                        transform: reference?.transform ?? part.transform, cubes: part.cubes,
                        children: Dictionary(uniqueKeysWithValues: part.children.map { key, value in (key, expected(value, name: key)) }),
                        visible: reference?.visible ?? part.visible)
                }
                let reference = expected(root, name: "")
                for name in parts.keys.sorted() {
                    let before = try XCTUnwrap(ArticulatedModel.anchor(reference, name: name, data: .compound([:])))
                    let after = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: data))
                    for column in 0..<4 {
                        for row in 0..<4 {
                            XCTAssertEqual(before[column][row], after[column][row], accuracy: 0.00001, "\(key), \(layer), \(name)")
                        }
                    }
                }
                let actual = ArticulatedModel.faces(root, data: data)
                let expected = ArticulatedModel.faces(reference, data: .compound([:]))
                XCTAssertEqual(actual.count, expected.count, key)
                for (a, b) in zip(actual, expected) {
                    for (p, q) in zip(a, b) {
                        for (x, y) in zip(p, q) {
                            XCTAssertEqual(x, y, accuracy: 0.00005, key)
                        }
                    }
                }
                XCTAssertTrue(EntityModelParts.requiresPose(data))
            }
        }
    }

    func testMissingFalseUnknownFlagsAndForeignNamespacesKeepTheirPreviousGeometry() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for (kind, flag) in poses {
            let root = try XCTUnwrap(models.parts[kind.uppercased()])
            let standing = ArticulatedModel.faces(root, data: try entity(kind).data)
            let values: [NBT] =
                kind == "bat"
                ? [.byte(0), .byte(2), .byte(-2), .int(4), .string("true"), .compound([:])] : [.byte(0), .byte(-1), .int(2), .string("true"), .compound([:])]
            for value in values {
                let entity = try entity(kind, flag: flag, value: value)
                XCTAssertEqual(ArticulatedModel.faces(root, data: entity.data), standing)
                XCTAssertEqual(entity.data[flag], value)
                XCTAssertEqual(EntityModelParts.requiresPose(entity.data), ["cat", "enderman", "bat", "parrot"].contains(kind))
            }
            let foreign = try entity("example:" + kind, flag: flag)
            XCTAssertEqual(ArticulatedModel.faces(root, data: foreign.data), ArticulatedModel.faces(root, data: try entity("example:" + kind).data))
            XCTAssertFalse(EntityModelParts.requiresPose(foreign.data))
        }
    }

    func testFlyingBatHasVisibleWingsBeyondTheHeadWithoutChangingSavedData() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["BAT"])
        for flag: NBT in [.byte(0), .byte(2), .int(4)] {
            let bat = try entity("bat", flag: "BatFlags", value: flag)
            let head = ArticulatedModel.faces(root, data: bat.data, only: ["head"]).flatMap { $0 }
            let left = ArticulatedModel.faces(root, data: bat.data, only: ["left_wing_tip"]).flatMap { $0 }
            let right = ArticulatedModel.faces(root, data: bat.data, only: ["right_wing_tip"]).flatMap { $0 }
            XCTAssertGreaterThan(try XCTUnwrap(left.map { $0[0] }.max()), try XCTUnwrap(head.map { $0[0] }.max()))
            XCTAssertLessThan(try XCTUnwrap(right.map { $0[0] }.min()), try XCTUnwrap(head.map { $0[0] }.min()))
            XCTAssertEqual(bat.data["BatFlags"], flag)
        }
    }

    func testRestingBatUsesTheLowFlagBitAndIgnoresSavedLookPitchWithoutLosingOtherBits() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["BAT"])
        let baseline = ArticulatedModel.faces(root, data: try entity("bat", flag: "BatFlags").data)
        for value: NBT in [.byte(1), .byte(3), .byte(5), .byte(-1), .byte(127)] {
            let bat = try entity("bat", flag: "BatFlags", value: value)
            guard case .compound(var fields) = bat.data else { return XCTFail("Invalid fixture") }
            fields["Rotation"] = .list(type: 5, [.float(0), .float(47)])
            XCTAssertEqual(ArticulatedModel.faces(root, data: .compound(fields)), baseline)
            XCTAssertEqual(bat.data["BatFlags"], value)
        }
        XCTAssertTrue(SavedAnimalPose.active(try entity("bat", flag: "BatFlags").data))
    }

    func testFoxPosePrecedenceAndSleepingHeadIgnoreRuntimeLookPitch() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["FOX"])
        let sleep = try entity("fox", flag: "Sleeping").data
        let crouch = try entity("fox", flag: "Crouching").data
        guard case .compound(var sleeping) = sleep, case .compound(var crouching) = crouch else { return XCTFail("Invalid fixture") }
        sleeping["Sitting"] = .byte(1)
        sleeping["Rotation"] = .list(type: 5, [.float(0), .float(35)])
        XCTAssertEqual(ArticulatedModel.faces(root, data: .compound(sleeping)), ArticulatedModel.faces(root, data: sleep))
        crouching["Sitting"] = .byte(1)
        XCTAssertEqual(ArticulatedModel.faces(root, data: .compound(crouching)), ArticulatedModel.faces(root, data: crouch))
    }

    func testWorldPreviewExportPickingAndCollarsUseOnePoseAndKeepExactNBT() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for (kind, flag) in poses {
            for age in kind == "cat" || kind == "fox" ? [0, -24000] : [0] {
                let entity = try entity(kind, flag: flag, age: age)
                let original = entity.data
                let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
                let empty = TerrainPacket(
                    address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
                let world = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column)
                let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
                let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
                let preview = try EntityPreview.build(before: entity, after: entity, materials: materials)
                let points = world.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) } }
                XCTAssertEqual(points, mesh.faces.map { Array($0.points) })
                XCTAssertEqual(points, shape.faces)
                XCTAssertEqual(points, preview.shape?.faces)
                XCTAssertTrue(world.issues.isEmpty)
                XCTAssertTrue(mesh.limitations.isEmpty)
                XCTAssertTrue(world.billboards.isEmpty)
                let face = try XCTUnwrap(shape.faces.first)
                let target = face.reduce(SIMD3<Float>.zero, +) / 4
                let normal = simd_normalize(simd_cross(face[1] - face[0], face[2] - face[0]))
                let point = SIMD3<Double>(Double(target.x), Double(target.y), Double(target.z))
                let direction = SIMD3<Double>(Double(normal.x), Double(normal.y), Double(normal.z))
                XCTAssertNotNil(shape.intersection(origin: point + direction * 2, direction: -direction))
                XCTAssertEqual(entity.data, original)
                XCTAssertEqual(entity.data["UUID"], .ints([1, 2, 3, 4]))
                XCTAssertEqual(entity.data["Foreign"]?["Empty"], .list(type: 4, []))
            }
        }
    }

    private func entity(_ kind: String, flag: String? = nil, value: NBT = .byte(1), age: Int = 0) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string(kind.contains(":") ? kind : "minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
            "Age": .int(Int32(age)), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        if kind == "cat" { fields["Owner"] = .ints([5, 6, 7, 8]) }
        if let flag {
            fields[flag] = flag == "carriedBlockState" && value == .byte(1) ? .compound(["Name": .string("minecraft:grass_block")]) : value
        }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
