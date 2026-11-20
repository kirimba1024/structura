import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class CamelPoseTests: XCTestCase {
    private struct Part: Decodable {
        let matrix: [Float]
        let visible: Bool
        let children: [String: Part]
    }
    private struct Pose: Decodable {
        let parts: Part
        let mesh: [[[Float]]]
    }
    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha256 = "client_sha256"
            case poseClock = "pose_clock"
            case youngTransform = "young_transform"
            case poses
        }

        let version: String
        let clientSha256: String
        let poseClock: Int
        let youngTransform: [Float]
        let poses: [String: Pose]
    }

    func testSavedSittingMovesTheBodyToItsNativeRestPosition() throws {
        let native = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["CAMEL"])
        let saved = try entity(sitting: true)
        let pose = try XCTUnwrap(native.poses["true-false-false-false-0.0"])
        XCTAssertTrue(EntityModelParts.requiresPose(saved.data))
        try compare(ArticulatedModel.anchor(root, name: "body", data: saved.data), XCTUnwrap(pose.parts.children["body"]).matrix, label: "sitting body")
    }

    func testEightyNativeMeshesMatricesVisibilityAndYoungTransformsMatch() throws {
        let native = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSha256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.poseClock, 64)
        XCTAssertEqual(native.poses.count, 80)
        for sitting in [false, true] {
            for saddle in [false, true] {
                for rider in [false, true] {
                    for baby in [false, true] {
                        for pitch: Float in [-90, -25, 0, 45, 90] {
                            let key = "\(sitting)-\(saddle)-\(rider)-\(baby)-\(pitch)"
                            let pose = try XCTUnwrap(native.poses[key])
                            let root = try XCTUnwrap(models.parts[baby ? "CAMEL_BABY" : "CAMEL"])
                            let saved = try entity(sitting: sitting, saddle: saddle, rider: rider, baby: baby, pitch: pitch)
                            if baby { XCTAssertEqual(root.transform, native.youngTransform) }
                            func visit(_ part: Part, name: String) throws {
                                XCTAssertEqual(EntityModelParts.visible(name, data: saved.data), part.visible, key + " / " + name)
                                try compare(ArticulatedModel.anchor(root, name: name, data: saved.data), part.matrix, label: key + " / " + name)
                                for (name, child) in part.children { try visit(child, name: name) }
                            }
                            try visit(pose.parts, name: "")
                            let actual = ordered(ArticulatedModel.faces(root, data: saved.data))
                            let expected = ordered(pose.mesh)
                            XCTAssertEqual(actual.count, expected.count, key)
                            for (a, b) in zip(actual, expected) { for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 0.0001, key) } }
                        }
                    }
                }
            }
        }
    }

    func testInvertedNameKeepsSavedSittingAndYoungPartsWithNativePitch() throws {
        let native = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for sitting in [false, true] {
            for baby in [false, true] {
                for pitch: Float in [-90, 0, 90] {
                    let root = try XCTUnwrap(models.parts[baby ? "CAMEL_BABY" : "CAMEL"])
                    let saved = try entity(sitting: sitting, baby: baby, pitch: pitch, named: true)
                    let nativePitch: Float = pitch == 0 ? 0 : -pitch
                    let key = "\(sitting)-false-false-\(baby)-\(nativePitch)"
                    let head = try XCTUnwrap(native.poses[key]?.parts.children["body"]?.children["head"])
                    XCTAssertTrue(NamedEntityPose.active(saved.data))
                    try compare(ArticulatedModel.anchor(root, name: "head", data: saved.data), head.matrix, label: key)
                }
            }
        }
    }

    func testUnknownPoseAndSaddleFieldsKeepTheirTypedDataAndStandingRest() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["CAMEL"])
        let base = try entity().data
        let standing = ArticulatedModel.faces(root, data: base)
        for pose: NBT? in [nil, .long(0), .long(1000), .string("-1"), .compound([:]), .float(.nan)] {
            guard case .compound(var data) = base else { return XCTFail("Invalid fixture") }
            data["LastPoseTick"] = pose
            let saved = NBT.compound(data)
            XCTAssertEqual(ArticulatedModel.faces(root, data: saved), standing)
            if pose?.number?.isNaN != true { XCTAssertEqual(saved["LastPoseTick"], pose) }
        }
        for item: NBT in [
            .compound([:]), .string("minecraft:saddle"), .compound(["id": .string("other:saddle")]),
            .compound(["id": .string("minecraft:saddle"), "count": .int(0)]),
        ] {
            guard case .compound(var data) = base else { return XCTFail("Invalid fixture") }
            data["SaddleItem"] = item
            data["Saddle"] = .byte(1)
            let saved = NBT.compound(data)
            XCTAssertEqual(ArticulatedModel.faces(root, data: saved), standing)
            XCTAssertEqual(saved["SaddleItem"], item)
            XCTAssertEqual(saved["Saddle"], .byte(1))
        }
        let foreign = try entity(sitting: true, id: "other:camel")
        XCTAssertFalse(EntityModelParts.requiresPose(foreign.data))
        XCTAssertTrue(EntityModelParts.visible("saddle", data: foreign.data))
    }

    func testWorldPreviewAndFoldedLegPickingShareGeometryWithoutChangingNBT() throws {
        let materials = try TestResources.java1211Materials()
        for baby in [false, true] {
            for named in [false, true] {
                let standing = try entity(baby: baby, named: named)
                let sitting = try entity(sitting: true, baby: baby, named: named)
                let original = try SNBT.encode(sitting.data)
                let mesh = try SurfaceMesh.build(entity: sitting, materials: materials)
                let shape = try XCTUnwrap(EntityShape.build(sitting, materials: materials))
                let preview = try EntityPreview.build(before: standing, after: sitting, materials: materials)
                XCTAssertTrue(mesh.limitations.isEmpty)
                XCTAssertEqual(mesh.faces.map { Array($0.points) }, shape.faces)
                XCTAssertEqual(preview.shape?.faces, shape.faces)
                XCTAssertNotEqual(shape.faces, try EntityShape.build(standing, materials: materials)?.faces)
                let face = try XCTUnwrap(shape.faces.max { a, b in a.map(\.x).max()! < b.map(\.x).max()! })
                let vertex = try XCTUnwrap(face.max { $0.x < $1.x })
                let center = face.reduce(SIMD3<Float>.zero, +) / 4
                let target = vertex * 0.95 + center * 0.05
                let normal = simd_normalize(simd_cross(face[1] - face[0], face[2] - face[0]))
                let point = SIMD3<Double>(Double(target.x), Double(target.y), Double(target.z))
                let direction = SIMD3<Double>(Double(normal.x), Double(normal.y), Double(normal.z))
                XCTAssertNotNil(shape.intersection(origin: point + direction * 2, direction: -direction))
                XCTAssertEqual(try SNBT.encode(sitting.data), original)
                XCTAssertEqual(sitting.data["LastPoseTick"], .long(-1234))
                XCTAssertEqual(sitting.data["UUID"], standing.data["UUID"])
                XCTAssertEqual(sitting.data["Foreign"], .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]))
            }
        }
    }

    func testNativeSaddleAndReinsFaceCountsHaveOneVisibilityOwner() throws {
        let materials = try TestResources.java1211Materials()
        for sitting in [false, true] {
            for baby in [false, true] {
                XCTAssertEqual(try SurfaceMesh.build(entity: entity(sitting: sitting, baby: baby), materials: materials).faces.count, 72)
                XCTAssertEqual(try SurfaceMesh.build(entity: entity(sitting: sitting, saddle: true, baby: baby), materials: materials).faces.count, 120)
                let ridden = try entity(sitting: sitting, saddle: true, rider: true, baby: baby)
                let root = try XCTUnwrap(materials.objects?.parts[baby ? "CAMEL_BABY" : "CAMEL"])
                let passenger = try XCTUnwrap(WorldEntity.read(try XCTUnwrap(ridden.data["Passengers"])).first)
                XCTAssertEqual(ArticulatedModel.faces(root, data: ridden.data).count, 138)
                let passengerFaces = try SurfaceMesh.build(entity: passenger, materials: materials).faces.count
                XCTAssertEqual(try SurfaceMesh.build(entity: ridden, materials: materials).faces.count, 138 + passengerFaces)
            }
        }
    }

    private func reference() throws -> Native {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeCamelPoses", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
    }

    private func entity(
        sitting: Bool = false, saddle: Bool = false, rider: Bool = false, baby: Bool = false, pitch: Float = 0, named: Bool = false,
        id: String = "minecraft:camel"
    ) throws -> WorldEntity {
        var data: [String: NBT] = [
            "id": .string(id), "LastPoseTick": .long(sitting ? -1234 : 1234), "Age": .int(baby ? -24000 : 0), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Rotation": .list(type: 5, [.float(0), .float(pitch)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        if saddle { data["SaddleItem"] = .compound(["id": .string("minecraft:saddle"), "count": .int(1)]) }
        if rider {
            data["Passengers"] = .list(
                type: 10, [.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(2), .double(0.5)])])])
        }
        if named { data["CustomName"] = .string("\"Dinnerbone\"") }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)])).first)
    }

    private func compare(_ actual: simd_float4x4?, _ expected: [Float], label: String) throws {
        let actual = try XCTUnwrap(actual)
        XCTAssertEqual(expected.count, 16)
        for column in 0..<4 {
            for row in 0..<4 { XCTAssertEqual(actual[column][row], expected[column * 4 + row] * (column == 3 && row < 3 ? 16 : 1), accuracy: 0.00005, label) }
        }
    }

    private func ordered(_ faces: [[[Float]]]) -> [[Float]] {
        faces.flatMap { $0 }.sorted { a, b in
            for (x, y) in zip(a, b) where abs(x - y) > 0.0001 { return x < y }
            return false
        }
    }
}
