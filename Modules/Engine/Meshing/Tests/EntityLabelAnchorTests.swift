import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

final class EntityLabelAnchorTests: XCTestCase {
    private struct Native: Decodable { let poses: [String: [String: [Float]]] }

    func testHeadTopIncludingEarsAndBeakMatchesNativeMatricesAtEverySavedPitchAndYaw() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeHeadSiblings", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        for kind in ["rabbit", "chicken"] {
            let layer = try XCTUnwrap(models.creatures[kind]?.layer)
            let root = try XCTUnwrap(models.parts[layer])
            for pitch in [-35, 0, 80] {
                let matrices = try XCTUnwrap(native.poses["\(kind)-\(pitch)"])
                for yaw in [0, 90, 237] {
                    let entity = try entity(kind, yaw: Float(yaw), pitch: Float(pitch))
                    let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
                    XCTAssertNotNil(shape.labelAnchor)
                    var vertices: [SIMD3<Double>] = []
                    let angle = Double(yaw) * .pi / 180
                    for (name, values) in matrices {
                        let part = try XCTUnwrap(root.children[name] ?? root.children["head"]?.children[name])
                        let matrix = simd_float4x4(
                            (0..<4).map { column in SIMD4(values[column * 4], values[column * 4 + 1], values[column * 4 + 2], values[column * 4 + 3]) })
                        for vertex in part.cubes.flatMap(\.quads).flatMap({ $0 }) {
                            let p = matrix * SIMD4(vertex[0] / 16, vertex[1] / 16, vertex[2] / 16, 1)
                            let x = -Double(p.x)
                            let z = Double(p.z)
                            vertices.append(entity.position + SIMD3(cos(angle) * x - sin(angle) * z, 1.501 - Double(p.y), sin(angle) * x + cos(angle) * z))
                        }
                    }
                    let expected = try top(vertices)
                    let actual = shape.labelPosition()
                    for axis in 0..<3 { XCTAssertEqual(actual[axis], expected[axis], accuracy: 0.00003, "\(kind), \(pitch), \(yaw), \(axis)") }
                }
            }
        }
    }

    func testHorseHeadFollowsAgeSavedPoseAndLargeWorldCoordinatesWithoutUsingTheBodyCenter() throws {
        let materials = try TestResources.java1211Materials()
        let adult = try entity("horse", yaw: 71)
        let baby = try entity("horse", yaw: 71, fields: ["Age": .int(-24000)])
        let raised = try entity("horse", yaw: 71, pitch: 40)
        let shapes = try [adult, baby, raised].map { try XCTUnwrap(EntityShape.build($0, materials: materials)) }
        for shape in shapes {
            XCTAssertNotNil(shape.labelAnchor)
            XCTAssertGreaterThan(shape.labelPosition().y, shape.lower.y)
            XCTAssertLessThanOrEqual(shape.labelPosition().y, shape.upper.y + 0.00003)
        }
        XCTAssertLessThan(shapes[1].labelPosition().y, shapes[0].labelPosition().y - 0.2)
        XCTAssertGreaterThan(simd_length(shapes[0].labelPosition() - shapes[2].labelPosition()), 0.05)
        let delta = SIMD3<Double>(29_000_000, 300, -29_000_000)
        let moved = try XCTUnwrap(WorldEntity.read(.list(type: 10, try EntityTree.translated([adult.data], by: delta))).first)
        let far = try XCTUnwrap(EntityShape.build(moved, materials: materials))
        for axis in 0..<3 { XCTAssertEqual(far.labelPosition()[axis] - delta[axis], shapes[0].labelPosition()[axis], accuracy: 0.00003) }
        XCTAssertGreaterThan(
            simd_length(
                SIMD2(
                    shapes[0].labelPosition().x - (shapes[0].lower.x + shapes[0].upper.x) / 2,
                    shapes[0].labelPosition().z - (shapes[0].lower.z + shapes[0].upper.z) / 2)), 0.2)
    }

    func testAnimatedHeadAnchorMatchesTheActualSurfaceMotionIncludingDeathRoot() throws {
        let materials = try TestResources.java1211Materials()
        let entity = try entity("zombie")
        let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
        let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
        let head = mesh.faces.filter { face in
            let ys = face.points.map { Double($0.y) + shape.origin.y }
            return (ys.min() ?? 0) >= entity.position.y + 1.4 && (ys.max() ?? 0) > entity.position.y + 1.51
        }
        XCTAssertGreaterThanOrEqual(head.count, 5)
        for clip in [EntityAnimationID.still, .walk, .death] {
            for time in [0.0, 0.2, 0.7] {
                let vertices = head.flatMap { face -> [SIMD3<Double>] in
                    let motion = face.motion.map { EntityMotion.sample($0, at: time, clip: clip, clipTime: time) } ?? .identity
                    return face.points.map { shape.origin + SIMD3<Double>(motion.point($0)) }
                }
                let expected = try top(vertices)
                let actual = shape.labelPosition(at: time, clip: clip, clipTime: time)
                for axis in 0..<3 { XCTAssertEqual(actual[axis], expected[axis], accuracy: 0.0001, "\(clip), \(time), \(axis)") }
            }
        }
    }

    func testDragonHeadUsesTheRenderedAssemblyForSavedFlyingAndSittingPhases() throws {
        let materials = try TestResources.java1211Materials()
        var positions: [SIMD3<Double>] = []
        for phase in [0, 5, 7] {
            let entity = try entity("ender_dragon", fields: ["DragonPhase": .int(Int32(phase))])
            let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            XCTAssertNotNil(shape.labelAnchor)
            let head = shape.labelPosition()
            XCTAssertLessThan(head.z, entity.position.z - 3)
            XCTAssertGreaterThan(head.y, shape.lower.y)
            let distance = mesh.faces.flatMap { Array($0.points) }.map { abs(Double($0.y) + shape.origin.y - head.y) }.min()
            XCTAssertLessThan(try XCTUnwrap(distance), 0.0001)
            positions.append(head)
        }
        XCTAssertGreaterThan(simd_length(positions[0] - positions[1]), 0.1)
        XCTAssertEqual(positions[1], positions[2])
    }

    func testPreparedHeadAnimationSamplingCost() throws {
        let materials = try TestResources.java1211Materials()
        let shapes = try ["horse", "camel", "rabbit", "zombie"].map { try XCTUnwrap(EntityShape.build(entity($0), materials: materials)) }
        var checksum = 0.0
        var samples: [Double] = []
        for frame in 0..<300 {
            let start = ProcessInfo.processInfo.systemUptime
            for shape in shapes { checksum += shape.labelPosition(at: Double(frame) / 30, clip: .walk).y }
            if frame >= 20 { samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        }
        XCTAssertTrue(checksum.isFinite)
        let sorted = samples.sorted()
        print(
            "HEAD_ANCHOR_COST four_entities_ms_median=\(sorted[sorted.count / 2]) p95=\(sorted[Int(Double(sorted.count - 1) * 0.95)]) samples=\(samples.count)")
    }

    private func entity(_ kind: String, yaw: Float = 0, pitch: Float = 0, fields: [String: NBT] = [:]) throws -> WorldEntity {
        let data: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(12.25), .double(64.5), .double(-8.75)]),
            "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
        ]
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data.merging(fields) { _, new in new })])).first)
    }
    private func top(_ vertices: [SIMD3<Double>]) throws -> SIMD3<Double> {
        XCTAssertFalse(vertices.isEmpty)
        let lower = try SIMD3(XCTUnwrap(vertices.map(\.x).min()), XCTUnwrap(vertices.map(\.y).min()), XCTUnwrap(vertices.map(\.z).min()))
        let upper = try SIMD3(XCTUnwrap(vertices.map(\.x).max()), XCTUnwrap(vertices.map(\.y).max()), XCTUnwrap(vertices.map(\.z).max()))
        return SIMD3((lower.x + upper.x) / 2, upper.y, (lower.z + upper.z) / 2)
    }
}
