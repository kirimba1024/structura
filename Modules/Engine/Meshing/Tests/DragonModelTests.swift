import Assets
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

final class DragonModelTests: XCTestCase {
    func testNativeAssemblyRestoresNeckTailWingsAndFeet() throws {
        let materials = try TestResources.java1211Materials()
        let root = try XCTUnwrap(materials.objects?.parts["ENDER_DRAGON"])
        let posed = try XCTUnwrap(DragonModel.assembly(root, phase: 0))
        XCTAssertEqual(posed.children.keys.filter { $0.hasPrefix("neck_") }.count, 5)
        XCTAssertEqual(posed.children.keys.filter { $0.hasPrefix("tail_") }.count, 12)
        XCTAssertNil(posed.children["neck"])
        XCTAssertEqual(DragonModel.geometry(root, phase: 0)?.count, 390)
        XCTAssertEqual(posed.transform[1], -31.7262478, accuracy: 0.00001)
        XCTAssertEqual(posed.transform[2], -32)
        XCTAssertEqual(posed.transform[3], 0.0005972333, accuracy: 0.0000001)
        let head = try XCTUnwrap(posed.children["head"])
        let tail = try XCTUnwrap(posed.children["tail_11"])
        XCTAssertEqual(head.transform[1], 23.7577496, accuracy: 0.004)
        XCTAssertEqual(head.transform[2], -61.7422256, accuracy: 0.004)
        XCTAssertEqual(tail.transform[1], 24.3734322, accuracy: 0.006)
        XCTAssertEqual(tail.transform[2], 168.7528839, accuracy: 0.006)
        for (side, sign) in [("left", Float(1)), ("right", Float(-1))] {
            let wing = try XCTUnwrap(posed.children[side + "_wing"])
            let tip = try XCTUnwrap(wing.children[side + "_wing_tip"])
            XCTAssertEqual(wing.transform[3], -0.075, accuracy: 0.000001)
            XCTAssertEqual(wing.transform[4], -0.25 * sign, accuracy: 0.000001)
            XCTAssertEqual(wing.transform[5], -0.1 * sign, accuracy: 0.000001)
            XCTAssertEqual(tip.transform[5], 1.0569731 * sign, accuracy: 0.000001)
            let leg = try XCTUnwrap(posed.children[side + "_front_leg"])
            let lower = try XCTUnwrap(leg.children[side + "_front_leg_tip"])
            let foot = try XCTUnwrap(lower.children[side + "_front_foot"])
            XCTAssertEqual(leg.transform[3], 1.3017108, accuracy: 0.000001)
            XCTAssertEqual(lower.transform[3], -0.501711, accuracy: 0.000001)
            XCTAssertEqual(foot.transform[3], 0.751711, accuracy: 0.000001)
        }
        for phase in [5, 6, 7] {
            let sitting = try XCTUnwrap(DragonModel.assembly(root, phase: phase))
            XCTAssertEqual(sitting.children["head"]?.transform[3], Float.pi / 4)
            XCTAssertNotEqual(sitting.children["head"]?.transform[1], head.transform[1])
            XCTAssertEqual(DragonModel.geometry(root, phase: phase)?.count, 390)
        }
    }

    func testWorldPreviewAndInspectionShareTheCompleteDragonAtSavedAngles() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for yaw in [Float(0), 90, -135] {
            for pitch in [Float(0), 25] {
                let dragon = try entity(yaw: yaw, pitch: pitch)
                let point = try EntityTree.block(dragon.data)
                let owner = point.column
                let mesh = try SurfaceMesh.build(entity: dragon, materials: materials)
                let model = try SelectionModel.build(mesh, materials: materials)
                XCTAssertEqual(mesh.faces.count, 390)
                XCTAssertEqual(model.faces, 390)
                let shape = try XCTUnwrap(EntityShape.build(dragon, materials: materials))
                XCTAssertEqual(shape.faces.count, 390)
                let column = ChunkColumn(address: owner, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [dragon])
                let empty = TerrainPacket(address: owner, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
                let world = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column)
                XCTAssertEqual(world.objects.count, 390)
                let offset = SIMD3<Float>(Float(owner.x * 16 - point.x), -Float(point.y), Float(owner.z * 16 - point.z))
                for (rendered, inspected) in zip(world.objects, shape.faces) {
                    for (actual, expected) in zip(rendered.points, inspected) {
                        XCTAssertLessThan(simd_length(SIMD3(actual.x, actual.y, actual.z) + offset - expected), 0.00001)
                    }
                }
                let preview = try EntityPreview.build(before: dragon, after: dragon, materials: materials)
                XCTAssertEqual(preview.geometry.vertices.count, 390 * 6)
                XCTAssertEqual(preview.shape?.faces.count, 390)
                XCTAssertEqual(dragon.data["Foreign"]?.integer, 9_007_199_254_740_993)
            }
        }
    }

    func testRenderedBackBodyAndBothWingsRemainSelectableBeforeUnfinishedTerrain() async throws {
        let materials = try TestResources.java1211Materials()
        for yaw in [Float(0), 90, -135] {
            for pitch in [Float(0), 25] {
                let dragon = try entity(yaw: yaw, pitch: pitch)
                let owner = try EntityTree.block(dragon.data).column
                let shape = try XCTUnwrap(EntityShape.build(dragon, materials: materials))
                let points: [(SIMD3<Double>, SIMD3<Double>)] = [
                    (SIMD3(0, 12, -0.5), SIMD3(0, -1, 0)), (SIMD3(2, 3, -0.5), SIMD3(-1, 0, 0)),
                    (SIMD3(-2.5, 12, -1), SIMD3(0, -1, 0)), (SIMD3(2.5, 12, -1), SIMD3(0, -1, 0)),
                ]
                let angle = Double(yaw) * Double.pi / 180
                func rotated(_ p: SIMD3<Double>) -> SIMD3<Double> { SIMD3(cos(angle) * p.x - sin(angle) * p.z, p.y, sin(angle) * p.x + cos(angle) * p.z) }
                for (index, sample) in points.enumerated() {
                    let eye = dragon.position + rotated(sample.0)
                    let direction = rotated(sample.1)
                    XCTAssertNotNil(shape.intersection(origin: eye, direction: direction), "Visible dragon surface \(index), yaw \(yaw)")
                    var ray = BlockRay(origin: eye, direction: direction, entityShape: { _ in shape })
                    ray.maximumDistance = 128
                    ray.entityColumns = { _, _ in [owner] }
                    let selected = try await ray.target { address in
                        guard (-2...1).contains(address.x), (-2...1).contains(address.z) else { throw WorldError.notGenerated }
                        return ChunkColumn(
                            address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: address == owner ? [dragon] : [])
                    }
                    guard case .entity(let value) = selected else {
                        XCTFail("Missed rendered dragon surface \(index), yaw \(yaw)")
                        continue
                    }
                    XCTAssertEqual(value, dragon)
                }
            }
        }
    }

    private func entity(yaw: Float, pitch: Float) throws -> WorldEntity {
        let data: NBT = .compound([
            "id": .string("minecraft:ender_dragon"), "Pos": .list(type: 6, [.double(-0.25), .double(64.25), .double(-0.25)]),
            "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]), "DragonPhase": .int(0), "Foreign": .long(9_007_199_254_740_993),
        ])
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
    }
}
