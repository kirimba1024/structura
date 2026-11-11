import Assets
import Foundation
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest
import simd

final class EntityDisplayTests: XCTestCase {
    private func entity(_ kind: String = "block_display", fields: [String: NBT] = [:]) throws -> WorldEntity {
        var data: [String: NBT] = [
            "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "block_state": .compound(["Name": .string("minecraft:stone")]), "Foreign": .long(9_007_199_254_740_993),
        ]
        data.merge(fields) { _, saved in saved }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)])).first)
    }
    private func floats(_ values: [Float]) -> NBT { .list(type: 5, values.map(NBT.float)) }

    func testRowMajorAndDecomposedTransformsHaveTheSameNativeOrderAndBlockOrigin() throws {
        let materials = try TestResources.java1211Materials()
        let items = EntityItems(library: try XCTUnwrap(materials.objects), materials: materials)
        let decomposed = try entity(fields: [
            "transformation": .compound([
                "translation": floats([3, 4, 5]), "scale": floats([2, 3, 4]), "left_rotation": floats([0, 0, sqrt(0.5), sqrt(0.5)]),
                "right_rotation": .compound(["axis": floats([0, 1, 0]), "angle": .float(.pi / 2)]),
            ])
        ])
        let matrix = try entity(fields: ["transformation": floats([0, -3, 0, 3, 0, 0, 2, 4, -4, 0, 0, 5, 0, 0, 0, 1])])
        let first = try XCTUnwrap(items.quads(decomposed))
        let second = try XCTUnwrap(items.quads(matrix))
        XCTAssertEqual(first.count, 6)
        for (a, b) in zip(first.flatMap(\.points), second.flatMap(\.points)) { XCTAssertLessThan(simd_distance(a, b), 0.00001) }
        let points = first.flatMap(\.points)
        XCTAssertEqual(points.map(\.x).min()!, 0, accuracy: 0.00001)
        XCTAssertEqual(points.map(\.y).min()!, 4, accuracy: 0.00001)
        XCTAssertEqual(points.map(\.z).min()!, 1, accuracy: 0.00001)
        XCTAssertEqual(points.map(\.x).max()!, 3, accuracy: 0.00001)
        XCTAssertEqual(points.map(\.y).max()!, 6, accuracy: 0.00001)
        XCTAssertEqual(points.map(\.z).max()!, 5, accuracy: 0.00001)
        XCTAssertEqual(decomposed.data["Foreign"], .long(9_007_199_254_740_993))
    }

    func testEntityRotationIsOutsideTheSavedTransformAndZeroScaleIsAllowed() throws {
        let materials = try TestResources.java1211Materials()
        let items = EntityItems(library: try XCTUnwrap(materials.objects), materials: materials)
        let value = try entity(fields: ["Rotation": floats([90, 0]), "transformation": .compound(["translation": floats([2, 0, 0])])])
        let points = try XCTUnwrap(items.quads(value)).flatMap(\.points)
        XCTAssertEqual(points.map(\.x).min()!, -1, accuracy: 0.00001)
        XCTAssertEqual(points.map(\.z).min()!, 2, accuracy: 0.00001)
        let flat = try entity(fields: ["transformation": .compound(["scale": floats([1, 0, 1])])])
        XCTAssertTrue(try XCTUnwrap(items.quads(flat)).flatMap(\.points).allSatisfy { $0.y == 0 })
        let chest = try entity(fields: ["block_state": .compound(["Name": .string("minecraft:chest")])])
        XCTAssertTrue(try XCTUnwrap(items.quads(chest)).isEmpty)
    }

    func testBillboardsUseTheCameraInStillModeAndTheSameGeometryForPicking() throws {
        let materials = try TestResources.java1211Materials()
        for mode in ["center", "vertical", "horizontal", "fixed"] {
            let value = try entity(fields: ["billboard": .string(mode), "transformation": .compound(["translation": floats([2, 0, 0])])])
            let mesh = try SurfaceMesh.build(entity: value, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(value, materials: materials))
            let facing = shape.facing(SIMD3(0, 0, 1))
            if mode == "center" || mode == "vertical" {
                XCTAssertEqual(facing.lower.x, -3, accuracy: 0.00001)
                XCTAssertEqual(facing.upper.z, 0, accuracy: 0.00001)
                let motion = try XCTUnwrap(mesh.faces.first?.motion)
                let point = EntityMotion.sample(motion, at: 0, clip: .still, forward: SIMD3(0, 0, 1)).point(SIMD3(2, 0, 0))
                XCTAssertLessThan(simd_distance(point, SIMD3(-2, 0, 0)), 0.00001)
                XCTAssertNotNil(facing.intersection(origin: SIMD3(-2.5, 0.5, -4), direction: SIMD3(0, 0, 1)))
            } else {
                XCTAssertEqual(facing.lower.x, 2, accuracy: 0.00001)
            }
            let preview = try EntityPreview.build(before: value, after: value, materials: materials).geometry
            XCTAssertEqual(preview.motions.count, mode == "fixed" ? 0 : 1)
        }
    }

    func testTextKeepsLongContentsColorsOpacityAndLineBreaks() throws {
        let materials = try TestResources.java1211Materials()
        let text = String(repeating: "W", count: 160) + "\nW"
        let component = String(decoding: try JSONSerialization.data(withJSONObject: ["text": text, "color": "red"]), as: UTF8.self)
        let value = try entity(
            "text_display", fields: ["text": .string(component), "line_width": .int(10000), "background": .int(0), "text_opacity": .byte(64)])
        let mesh = try SurfaceMesh.build(entity: value, materials: materials)
        XCTAssertEqual(mesh.faces.count, 161)
        XCTAssertTrue(mesh.limitations.isEmpty)
        XCTAssertTrue(mesh.faces.allSatisfy { abs($0.color.w - 64.0 / 255) < 0.00001 && $0.color.x > $0.color.z })
        XCTAssertGreaterThan(mesh.bounds!.upper.x - mesh.bounds!.lower.x, 20)
        XCTAssertGreaterThan(mesh.bounds!.upper.y - mesh.bounds!.lower.y, 0.25)
        XCTAssertEqual(value.data["text"], .string(component))
    }

    func testComponentArraysInheritTheFirstStyleAndExtrasKeepTheParentStyle() throws {
        let materials = try TestResources.java1211Materials()
        let components: [Any] = [
            [["text": "A", "color": "red", "bold": true], ["text": "B"]],
            ["text": "A", "color": "red", "extra": [["text": "B", "color": "blue"], ["text": "C"]]],
        ]
        for (index, component) in components.enumerated() {
            let raw = String(decoding: try JSONSerialization.data(withJSONObject: component), as: UTF8.self)
            let value = try entity("text_display", fields: ["text": .string(raw), "background": .int(0)])
            let mesh = try SurfaceMesh.build(entity: value, materials: materials)
            XCTAssertTrue(mesh.limitations.isEmpty)
            if index == 0 {
                XCTAssertEqual(mesh.faces.count, 4)
                XCTAssertTrue(mesh.faces.allSatisfy { $0.color.x > $0.color.z })
            } else {
                XCTAssertEqual(mesh.faces.count, 3)
                XCTAssertTrue(mesh.faces[0].color.x > mesh.faces[0].color.z)
                XCTAssertTrue(mesh.faces[1].color.x < mesh.faces[1].color.z)
                XCTAssertTrue(mesh.faces[2].color.x > mesh.faces[2].color.z)
            }
            XCTAssertEqual(value.data["text"], .string(raw))
        }
    }

    func testMalformedDisplaysStayVisibleAsIssuesWithoutChangingTheirNBT() throws {
        let materials = try TestResources.java1211Materials()
        let values = [floats([1, 2]), .compound(["scale": floats([1, .nan, 1])])]
        for transform in values {
            let value = try entity(fields: ["transformation": transform])
            let mesh = try SurfaceMesh.build(entity: value, materials: materials)
            XCTAssertTrue(mesh.limitations.contains { $0.contains("Invalid display") })
            XCTAssertFalse(mesh.faces.isEmpty)
            XCTAssertEqual(value.data["Foreign"], .long(9_007_199_254_740_993))
        }
    }
}
