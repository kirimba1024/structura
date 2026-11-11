import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class ArmadilloPoseTests: XCTestCase {
    private struct NativePart: Decodable {
        let transform: [Float]
        let matrix: [Float]
        let visible: Bool
        let skipDraw: Bool
        let children: [String: NativePart]
    }
    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha256 = "client_sha256"
            case poses
            case babyModels = "baby_models"
        }

        let version: String
        let clientSha256: String
        let poses: [String: NativePart]
        let babyModels: [String: [[[Float]]]]
    }

    func testAllNativeStateEntryTransformsVisibilityAndGeometryMatchThirtyReferences() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["ARMADILLO"])
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeArmadilloPoses", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSha256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.poses.count, 30)
        for state in ["idle", "scared", "rolling", "unrolling", "rolled", "unknown"] {
            for pitch: Float in [-90, -22.5, 0, 25, 90] {
                let key = "\(state)-\(pitch)"
                let reference = try XCTUnwrap(native.poses[key])
                let saved = try entity(state, pitch: pitch)
                let original = saved.data
                var expected: [[[Float]]] = []
                func visit(_ part: ModelPart, _ sample: NativePart, name: String, shown: Bool) throws {
                    XCTAssertEqual(EntityModelParts.visible(name, data: saved.data), sample.visible, key + " / " + name)
                    let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: saved.data))
                    var matrix = try self.matrix(sample.matrix)
                    matrix.columns.3.x *= 16
                    matrix.columns.3.y *= 16
                    matrix.columns.3.z *= 16
                    for column in 0..<4 { for row in 0..<4 { XCTAssertEqual(anchor[column][row], matrix[column][row], accuracy: 0.00005, key + " / " + name) } }
                    let included = shown && sample.visible
                    if included && !sample.skipDraw {
                        for cube in part.cubes {
                            for face in cube.quads {
                                expected.append(
                                    face.map { vertex in
                                        let p = matrix * SIMD4(vertex[0], vertex[1], vertex[2], 1)
                                        return [p.x, p.y, p.z, vertex[3], vertex[4]]
                                    })
                            }
                        }
                    }
                    for (child, value) in part.children.sorted(by: { $0.key < $1.key }) {
                        try visit(value, XCTUnwrap(sample.children[child]), name: child, shown: included)
                    }
                }
                try visit(root, reference, name: "", shown: true)
                let actual = ArticulatedModel.faces(root, data: saved.data)
                XCTAssertEqual(actual.count, expected.count, key)
                for (a, b) in zip(actual, expected) { for (p, q) in zip(a, b) { for (x, y) in zip(p, q) { XCTAssertEqual(x, y, accuracy: 0.0001, key) } } }
                XCTAssertTrue(EntityModelParts.requiresPose(saved.data))
                XCTAssertEqual(saved.data, original)
            }
        }
    }

    func testNamedPoseMirrorsTheNativeHeadInputBeforeClamping() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["ARMADILLO"])
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeArmadilloPoses", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        for state in ["idle", "rolling", "scared", "unrolling"] {
            for pitch: Float in [-90, 0, 90] {
                guard case .compound(var fields) = try entity(state, pitch: pitch).data else { return XCTFail("Invalid fixture") }
                fields["CustomName"] = .string("\"Dinnerbone\"")
                let data = NBT.compound(fields)
                let opposite: Float = pitch == 0 ? 0 : -pitch
                XCTAssertTrue(NamedEntityPose.active(data))
                let part = try XCTUnwrap(native.poses["\(state)-\(opposite)"]?.children["body"]?.children["head"])
                var expected = try matrix(part.matrix)
                expected.columns.3.x *= 16
                expected.columns.3.y *= 16
                expected.columns.3.z *= 16
                let actual = try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: data))
                for column in 0..<4 { for row in 0..<4 { XCTAssertEqual(actual[column][row], expected[column][row], accuracy: 0.00005) } }
            }
        }
    }

    func testYoungHierarchyMatchesThirtyMeshesRenderedByTheNativeBabyModel() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["ARMADILLO_BABY"])
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeArmadilloPoses", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.babyModels.count, 30)
        func ordered(_ faces: [[[Float]]]) -> [[Float]] {
            faces.flatMap { $0 }.sorted { a, b in
                for (x, y) in zip(a, b) where abs(x - y) > 0.0001 { return x < y }
                return false
            }
        }
        for state in ["idle", "scared", "rolling", "unrolling", "rolled", "unknown"] {
            for pitch: Float in [-90, -22.5, 0, 25, 90] {
                let key = "\(state)-\(pitch)"
                let saved = try entity(state, pitch: pitch, age: -24000)
                let expected = ordered(try XCTUnwrap(native.babyModels[key]))
                let actual = ordered(ArticulatedModel.faces(root, data: saved.data))
                XCTAssertEqual(actual.count, expected.count, key)
                for (a, b) in zip(actual, expected) { for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 0.0001, key) } }
            }
        }
    }

    func testUnknownMissingAndMalformedStatesUseIdleWithoutChangingTheirTypes() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["ARMADILLO"])
        let idle = ArticulatedModel.faces(root, data: try entity("idle").data)
        for state: NBT? in [
            nil, .string("SCARED"), .string("rolled"), .string("mod:scared"), .byte(1), .compound(["scared": .byte(1)]), .list(type: 8, [.string("scared")]),
        ] {
            let base = try entity("idle").data
            guard case .compound(var fields) = base else { return XCTFail("Invalid fixture") }
            fields["state"] = state
            let saved = NBT.compound(fields)
            XCTAssertEqual(ArticulatedModel.faces(root, data: saved), idle)
            XCTAssertEqual(saved["state"], state)
        }
        let foreign = try entity("scared", id: "other:armadillo")
        XCTAssertFalse(EntityModelParts.requiresPose(foreign.data))
        XCTAssertTrue(EntityModelParts.visible("cube", data: foreign.data))
        XCTAssertEqual(foreign.data["state"], .string("scared"))
    }

    func testClosedBodySkipsOnlyItsCubesAndKeepsTheNativeHeadAndFrontLegs() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["ARMADILLO"])
        let idle = try entity("idle")
        let closed = try entity("scared")
        XCTAssertEqual(ArticulatedModel.faces(root, data: idle.data).count, 60)
        XCTAssertEqual(ArticulatedModel.faces(root, data: closed.data).count, 36)
        XCTAssertFalse(EntityModelParts.visible("cube", data: idle.data))
        XCTAssertTrue(EntityModelParts.visible("head", data: closed.data))
        XCTAssertFalse(EntityModelParts.visible("tail", data: closed.data))
        XCTAssertFalse(ArticulatedModel.faces(root, data: closed.data, only: ["head"]).isEmpty)
        XCTAssertFalse(ArticulatedModel.faces(root, data: closed.data, only: ["left_front_leg"]).isEmpty)
    }

    func testWorldMeshPreviewAndExactRayUseTheSavedStateAndPreserveTypedNBT() throws {
        let materials = try TestResources.java1211Materials()
        for age in [0, -24000] {
            let before = try entity("idle", age: age)
            let after = try entity("scared", age: age)
            let original = try SNBT.encode(after.data)
            let standing = try SurfaceMesh.build(entity: before, materials: materials)
            let closed = try SurfaceMesh.build(entity: after, materials: materials)
            XCTAssertNotEqual(standing.faces.count, closed.faces.count)
            XCTAssertTrue(closed.limitations.isEmpty)
            let preview = try EntityPreview.build(before: before, after: after, materials: materials)
            XCTAssertEqual(preview.geometry.vertices.count, closed.faces.count * 6)
            let shape = try XCTUnwrap(preview.shape)
            let center = (shape.lower + shape.upper) / 2
            XCTAssertNotNil(shape.intersection(origin: SIMD3(center.x, center.y, shape.lower.z - 2), direction: SIMD3(0, 0, 1)))
            XCTAssertEqual(try SNBT.encode(after.data), original)
            XCTAssertEqual(after.data["UUID"], before.data["UUID"])
            XCTAssertEqual(after.data["Age"], .int(Int32(age)))
            XCTAssertEqual(after.data["Foreign"], .compound(["long": .long(73), "byte": .byte(1)]))
        }
    }

    private func entity(_ state: String, pitch: Float = 0, age: Int = 0, id: String = "minecraft:armadillo") throws -> WorldEntity {
        let data = NBT.compound([
            "id": .string(id), "state": .string(state), "UUID": .ints([1, 2, 3, 4]), "Age": .int(Int32(age)),
            "Pos": .list(type: 6, [.double(10.25), .double(64.5), .double(-4.75)]), "Rotation": .list(type: 5, [.float(0), .float(pitch)]),
            "Foreign": .compound(["long": .long(73), "byte": .byte(1)]),
        ])
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count, 16)
        return simd_float4x4(
            columns: (
                SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
                SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15])
            ))
    }
}
