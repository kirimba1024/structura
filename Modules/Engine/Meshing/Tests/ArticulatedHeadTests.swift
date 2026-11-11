import Assets
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class ArticulatedHeadTests: XCTestCase {
    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha256 = "client_sha256"
            case poses
        }

        let version: String
        let clientSha256: String
        let poses: [String: [String: [Float]]]
    }

    func testRabbitAndChickenHeadDetailsMatchTheNativeSetupMatrices() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeHeadSiblings", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSha256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.poses.count, 6)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for kind in ["rabbit", "chicken"] {
            for pitch in [-35, 0, 80] {
                for inverted in [false, true] {
                    let layer = try XCTUnwrap(models.creatures[kind]?.layer)
                    let root = try XCTUnwrap(models.parts[layer])
                    let saved: NBT = .compound([
                        "id": .string("minecraft:" + kind), "CustomName": .string(inverted ? "Dinnerbone" : "Normal"),
                        "Rotation": .list(type: 5, [.float(0), .float(Float(inverted ? -pitch : pitch))]),
                    ])
                    let reference = try XCTUnwrap(native.poses["\(kind)-\(pitch)"])
                    XCTAssertEqual(reference.count, kind == "rabbit" ? 4 : 3)
                    for (name, expected) in reference {
                        let actual = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: saved))
                        XCTAssertEqual(expected.count, 16)
                        for column in 0..<4 {
                            for row in 0..<4 {
                                XCTAssertEqual(
                                    actual[column][row], expected[column * 4 + row] * (column == 3 && row < 3 ? 16 : 1), accuracy: 0.00002,
                                    "\(kind), \(pitch), \(name), \(inverted)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testHeadAliasesAreSpeciesScopedAndNestedDetailsInheritOnlyOneRotation() throws {
        let part = ModelPart(transform: [0, 0, 0, 0, 0, 0, 1, 1, 1], cubes: [], children: [:])
        let expected = simd_float4x4(simd_quatf(angle: .pi / 6, axis: SIMD3(1, 0, 0)))
        for (kind, name) in [("rabbit", "left_ear"), ("rabbit", "right_ear"), ("rabbit", "nose"), ("chicken", "beak"), ("chicken", "red_thing")] {
            let head = ModelPart(transform: part.transform, cubes: [], children: [name: part])
            let root = ModelPart(transform: part.transform, cubes: [], children: ["head": head])
            let saved: NBT = .compound(["id": .string("minecraft:" + kind), "Rotation": .list(type: 5, [.float(0), .float(30)])])
            let actual = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: saved))
            for column in 0..<4 { for row in 0..<4 { XCTAssertEqual(actual[column][row], expected[column][row], accuracy: 0.00001) } }
            for id in ["minecraft:cow", "example:" + kind] {
                let unrelated = ModelPart(transform: part.transform, cubes: [], children: [name: part])
                let data: NBT = .compound(["id": .string(id), "Rotation": saved["Rotation"]!])
                let unchanged = try XCTUnwrap(ArticulatedModel.anchor(unrelated, name: name, data: data))
                for column in 0..<4 { XCTAssertEqual(unchanged[column], matrix_identity_float4x4[column]) }
            }
        }
    }

    func testSiblingHeadLayersFollowTheHeadButNestedLayersAreNotRotatedTwice() throws {
        let part = ModelPart(transform: [0, 0, 0, 0, 0, 0, 1, 1, 1], cubes: [], children: [:])
        let nested = ModelPart(transform: part.transform, cubes: [], children: ["hat": part])
        for children in [["head": part, "hat": part], ["head": nested]] {
            let root = ModelPart(transform: part.transform, cubes: [], children: children)
            let data: NBT = .compound(["id": .string("minecraft:player"), "Rotation": .list(type: 5, [.float(71), .float(30)])])
            let head = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: data))
            let hat = try XCTUnwrap(ArticulatedModel.anchor(root, name: "hat", data: data))
            let expected = simd_float4x4(simd_quatf(angle: .pi / 6, axis: SIMD3(1, 0, 0)))
            for axis in 0..<4 {
                for component in 0..<4 {
                    XCTAssertEqual(head[axis][component], expected[axis][component], accuracy: 0.00001)
                    XCTAssertEqual(hat[axis][component], expected[axis][component], accuracy: 0.00001)
                }
            }
        }
    }

    func testArmorStandHeadPoseAlsoMovesItsSiblingHelmetLayer() throws {
        let part = ModelPart(transform: [0, 0, 0, 0, 0, 0, 1, 1, 1], cubes: [], children: [:])
        let root = ModelPart(transform: part.transform, cubes: [], children: ["head": part, "hat": part])
        let data: NBT = .compound(["id": .string("minecraft:armor_stand"), "Pose": .compound(["Head": .list(type: 5, [.float(20), .float(35), .float(-10)])])])
        let head = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: data))
        let hat = try XCTUnwrap(ArticulatedModel.anchor(root, name: "hat", data: data))
        for axis in 0..<4 { XCTAssertEqual(head[axis], hat[axis]) }
        XCTAssertNotEqual(head.columns.1, matrix_identity_float4x4.columns.1)
    }
}
