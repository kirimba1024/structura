import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class WolfTailPoseTests: XCTestCase {
    private struct Part: Decodable {
        let matrix: [Float]
        let children: [String: Part]
    }
    private struct Angle: Decodable {
        private enum CodingKeys: String, CodingKey {
            case attribute
            case requestedHealth = "requested_health"
            case tame
            case angry
            case angle
        }

        let attribute: String
        let requestedHealth: Float
        let tame: Bool
        let angry: Bool
        let angle: Float
    }
    private struct Pose: Decodable {
        let attribute: String
        let health: Float
        let tame: Bool
        let angry: Bool
        let sitting: Bool
        let baby: Bool
        let tail: Part
        let mesh: [[[Float]]]
    }
    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha256 = "client_sha256"
            case defaultMaximum = "default_maximum"
            case attributes
            case angles
            case poses
        }

        let version: String
        let clientSha256: String
        let defaultMaximum: Float
        let attributes: [String: String]
        let angles: [Angle]
        let poses: [String: Pose]
    }

    func testInjuredTamedWolfUsesSavedTailInsteadOfTheStandingDefault() throws {
        let native = try reference()
        let pose = try XCTUnwrap(native.poses["hurt-false-false"])
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["WOLF"])
        let data = try entity(native, attribute: pose.attribute, health: pose.health).data
        XCTAssertTrue(EntityModelParts.requiresPose(data))
        try compare(ArticulatedModel.anchor(root, name: "tail", data: data), pose.tail.matrix, label: "injured tame wolf")
    }

    func testAll144AnglesMatchNativeHealthOwnerAngerAndAttributeModifiers() throws {
        let native = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["WOLF"])
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSha256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.defaultMaximum, 8)
        XCTAssertEqual(native.angles.count, 144)
        for sample in native.angles {
            let saved = try entity(native, attribute: sample.attribute, health: sample.requestedHealth, tame: sample.tame, angry: sample.angry)
            let matrix = try XCTUnwrap(ArticulatedModel.anchor(root, name: "tail", data: saved.data))
            XCTAssertEqual(matrix.columns.1.y, cos(sample.angle), accuracy: 0.00001, sample.attribute)
            XCTAssertEqual(matrix.columns.1.z, sin(sample.angle), accuracy: 0.00001, sample.attribute)
            XCTAssertEqual(matrix.columns.2.y, -sin(sample.angle), accuracy: 0.00001, sample.attribute)
            XCTAssertEqual(matrix.columns.2.z, cos(sample.angle), accuracy: 0.00001, sample.attribute)
        }
    }

    func test24NativeTailMeshesAndMatricesMatchStandingSittingAndBabyGeometry() throws {
        let native = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(native.poses.count, 24)
        for (key, pose) in native.poses.sorted(by: { $0.key < $1.key }) {
            let root = try XCTUnwrap(models.parts[pose.baby ? "WOLF_BABY" : "WOLF"])
            let saved = try entity(
                native, attribute: pose.attribute, health: pose.health, tame: pose.tame, angry: pose.angry, sitting: pose.sitting, baby: pose.baby)
            try compare(ArticulatedModel.anchor(root, name: "tail", data: saved.data), pose.tail.matrix, label: key)
            try compare(ArticulatedModel.anchor(root, name: "real_tail", data: saved.data), XCTUnwrap(pose.tail.children["real_tail"]).matrix, label: key)
            let actual = ordered(ArticulatedModel.faces(root, data: saved.data, only: ["tail"]))
            let expected = ordered(pose.mesh)
            XCTAssertEqual(actual.count, expected.count, key)
            for (a, b) in zip(actual, expected) { for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 0.0001, key) } }
        }
    }

    func testWorldPreviewAndExactShapeShareTheSavedTailWithoutChangingTypedNBT() throws {
        let native = try reference()
        let materials = try TestResources.java1211Materials()
        for baby in [false, true] {
            for sitting in [false, true] {
                for named in [false, true] {
                    let before = try entity(native, attribute: "base40", health: 40, sitting: sitting, baby: baby, named: named)
                    let after = try entity(native, attribute: "base40", health: 0, sitting: sitting, baby: baby, named: named)
                    let original = try SNBT.encode(after.data)
                    let mesh = try SurfaceMesh.build(entity: after, materials: materials)
                    let shape = try XCTUnwrap(EntityShape.build(after, materials: materials))
                    let preview = try EntityPreview.build(before: before, after: after, materials: materials)
                    XCTAssertTrue(mesh.limitations.isEmpty)
                    XCTAssertEqual(mesh.faces.map { Array($0.points) }, shape.faces)
                    XCTAssertEqual(preview.shape?.faces, shape.faces)
                    XCTAssertNotEqual(shape.faces, try EntityShape.build(before, materials: materials)?.faces)
                    let target = (shape.lower + shape.upper) / 2
                    XCTAssertNotNil(shape.intersection(origin: SIMD3(target.x, target.y, shape.lower.z - 2), direction: SIMD3(0, 0, 1)))
                    XCTAssertEqual(try SNBT.encode(after.data), original)
                    XCTAssertEqual(after.data["UUID"], before.data["UUID"])
                    XCTAssertEqual(after.data["Foreign"], .compound(["Long": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]))
                }
            }
        }
    }

    func testMalformedUnknownAndForeignFieldsKeepTheirDataAndPreviousTail() throws {
        let native = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["WOLF"])
        let base = try entity(native, attribute: "base40", health: 20, tame: false).data
        let standing = ArticulatedModel.faces(root, data: base)
        for fields: [String: NBT] in [
            ["Owner": .string("unknown")], ["Owner": .ints([1, 2, 3])], ["Owner": .compound([:])],
            ["Owner": .ints([1, 2, 3, 4]), "Health": .string("20")], ["Owner": .ints([1, 2, 3, 4]), "Health": .float(.nan)],
            ["AngerTime": .string("1")], ["id": .string("other:wolf"), "Owner": .ints([1, 2, 3, 4]), "AngerTime": .int(1)],
        ] {
            guard case .compound(var data) = base else { return XCTFail("Invalid fixture") }
            for (key, value) in fields { data[key] = value }
            let saved = NBT.compound(data)
            XCTAssertEqual(ArticulatedModel.faces(root, data: saved), standing)
            XCTAssertFalse(EntityModelParts.requiresPose(saved))
            for (key, value) in fields where value.number?.isNaN != true { XCTAssertEqual(saved[key], value) }
        }
    }

    func testUnknownMaxHealthModifiersExposeALimitationAndPreserveTheSource() throws {
        let native = try reference()
        let materials = try TestResources.java1211Materials()
        guard case .compound(var data) = try entity(native, attribute: "base40", health: 20).data else { return XCTFail("Invalid fixture") }
        data["attributes"] = .list(
            type: 10,
            [
                .compound([
                    "id": .string("minecraft:generic.max_health"), "base": .double(40),
                    "modifiers": .list(type: 10, [.compound(["id": .string("fixture:unknown"), "amount": .double(5), "operation": .string("other:unknown")])]),
                ])
            ])
        let saved = NBT.compound(data)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [saved])).first)
        let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
        XCTAssertTrue(mesh.limitations.contains { $0.contains("Wolf tail") })
        XCTAssertEqual(entity.data, saved)
        XCTAssertEqual(entity.data["attributes"], data["attributes"])
    }

    private func reference() throws -> Native {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeWolfTail", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
    }

    private func entity(
        _ native: Native, attribute: String, health: Float, tame: Bool = true, angry: Bool = false, sitting: Bool = false, baby: Bool = false,
        named: Bool = false
    ) throws -> WorldEntity {
        let attribute = try SNBT.decode(XCTUnwrap(native.attributes[attribute]))
        var data: [String: NBT] = [
            "id": .string("minecraft:wolf"), "Health": .float(health), "attributes": .list(type: 10, [attribute]),
            "AngerTime": .int(angry ? 1 : 0), "Sitting": .byte(sitting ? 1 : 0), "Age": .int(baby ? -24000 : 0), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Rotation": .list(type: 5, [.float(0), .float(0)]),
            "Foreign": .compound(["Long": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        if tame { data["Owner"] = .ints([5, 6, 7, 8]) }
        if named { data["CustomName"] = .string("\"Dinnerbone\"") }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)])).first)
    }

    private func compare(_ value: simd_float4x4?, _ expected: [Float], label: String) throws {
        let value = try XCTUnwrap(value)
        XCTAssertEqual(expected.count, 16)
        for column in 0..<4 {
            for row in 0..<4 {
                let target = expected[column * 4 + row] * (column == 3 && row < 3 ? 16 : 1)
                XCTAssertEqual(value[column][row], target, accuracy: 0.00005, label)
            }
        }
    }

    private func ordered(_ faces: [[[Float]]]) -> [[Float]] {
        faces.flatMap { $0 }.sorted { a, b in
            for (x, y) in zip(a, b) where abs(x - y) > 0.0001 { return x < y }
            return false
        }
    }
}
