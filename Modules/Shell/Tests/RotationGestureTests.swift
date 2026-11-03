import Editing
import MapsCore
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

final class RotationGestureTests: XCTestCase {
    func testPerspectiveRotationUnwrapsMultipleTurnsAndRejectsTheCenter() throws {
        let center = SIMD3<Double>(29_999_900, 120, -29_999_900)
        let plane = RotationPlane(center: center, u: SIMD3(1, 0, 0), v: SIMD3(0, 1, 0), radius: 2)
        let camera = CameraSnapshot(position: center + SIMD3(3, 2, 8), forward: simd_normalize(SIMD3<Float>(-3, -2, -8)), aspect: 1.5, inputAt: nil)
        func ray(_ degrees: Double) throws -> BlockRay {
            let point = try XCTUnwrap(camera.project(plane.point(at: degrees * Double.pi / 180)))
            return camera.ray(x: Double(point.x), y: Double(point.y))
        }
        var gesture = RotationGesture(plane: plane, ray: try ray(170), point: .zero, tangent: SIMD2(0, 80), fallbackScale: 80)
        for degrees in stride(from: 180.0, through: 910.0, by: 10) { _ = gesture.update(ray: try ray(degrees), point: .zero) }
        XCTAssertEqual(gesture.degrees(step: nil), 740, accuracy: 0.0001)
        XCTAssertEqual(gesture.degrees(step: 15), 735)
        let point = try XCTUnwrap(camera.project(center))
        _ = gesture.update(ray: camera.ray(x: Double(point.x), y: Double(point.y)), point: .zero)
        XCTAssertEqual(gesture.degrees(step: nil), 740, accuracy: 0.0001)
    }

    func testOrthographicRotationMeasuresThePlaneInsteadOfTheScreenEllipse() throws {
        let plane = RotationPlane(center: SIMD3(0, 70, 0), u: SIMD3(1, 0, 0), v: SIMD3(0, 0, 1), radius: 2)
        let camera = CameraSnapshot(
            position: SIMD3(5, 77, -5), forward: simd_normalize(SIMD3<Float>(-5, -7, 5)), aspect: 1.3, inputAt: nil, orthographicSpan: 12)
        func ray(_ degrees: Double) throws -> BlockRay {
            let point = try XCTUnwrap(camera.project(plane.point(at: degrees * Double.pi / 180)))
            return camera.ray(x: Double(point.x), y: Double(point.y))
        }
        var gesture = RotationGesture(plane: plane, ray: try ray(25), point: .zero, tangent: SIMD2(0, 80), fallbackScale: 80)
        _ = gesture.update(ray: try ray(82.25), point: .zero)
        XCTAssertEqual(gesture.degrees(step: nil), 57.25, accuracy: 0.0001)
        XCTAssertEqual(gesture.degrees(step: 5), 55)
    }

    func testEdgeOnRotationLocksTheScreenTangentAndPitchCanReverseAtItsLimit() {
        let plane = RotationPlane(center: .zero, u: SIMD3(1, 0, 0), v: SIMD3(0, 1, 0), radius: 2)
        let ray = BlockRay(origin: SIMD3(-10, 0, 0), direction: SIMD3(1, 0, 0))
        XCTAssertNil(plane.angle(for: ray))
        var gesture = RotationGesture(plane: plane, ray: ray, point: .zero, tangent: SIMD2(0, 80), fallbackScale: 80)
        _ = gesture.update(ray: ray, point: SIMD2(0, 80))
        XCTAssertEqual(gesture.degrees(step: nil), 180 / Double.pi, accuracy: 1e-10)
        gesture.limit(to: -20...20)
        XCTAssertEqual(gesture.degrees(step: nil), 20, accuracy: 1e-10)
        _ = gesture.update(ray: ray, point: SIMD2(0, 72))
        XCTAssertEqual(gesture.degrees(step: nil), 20 - 18 / Double.pi, accuracy: 1e-10)
        _ = gesture.update(ray: ray, point: SIMD2(0, -800))
        gesture.limit(to: -20...20)
        XCTAssertEqual(gesture.degrees(step: nil), -20, accuracy: 1e-10)
    }

    func testGridOrientationsComposeAll24OrientationsWithAFixedGridPivot() {
        let rotations = Set((-1...2).flatMap { x in (-1...2).flatMap { y in (-1...2).map { z in GridOrientation.euler(SIMD3(x, y, z)) } } })
        XCTAssertEqual(rotations.count, 24)
        let size = SIMD3(2, 3, 5)
        for rotation in rotations {
            XCTAssertEqual(GridOrientation.euler(rotation.angles / 90), rotation)
            XCTAssertEqual(SIMD3<Double>(rotation.originOffset(size: size)) + rotation.pivot(size: size), GridOrientation.identity.pivot(size: size))
            XCTAssertEqual(
                simd_dot(
                    SIMD3<Double>(rotation.vector(SIMD3(1, 0, 0))),
                    simd_cross(SIMD3<Double>(rotation.vector(SIMD3(0, 1, 0))), SIMD3<Double>(rotation.vector(SIMD3(0, 0, 1))))), 1)
            for axis in BlockAxis.allCases {
                XCTAssertEqual(rotation.rotated(around: axis, quarters: 4), rotation)
                XCTAssertEqual(rotation.rotated(around: axis, quarters: 1).rotated(around: axis, quarters: -1), rotation)
            }
        }
        XCTAssertNotEqual(
            GridOrientation.identity.rotated(around: .x, quarters: 1).rotated(around: .y, quarters: 1),
            GridOrientation.identity.rotated(around: .y, quarters: 1).rotated(around: .x, quarters: 1))
        for axis in BlockAxis.allCases {
            XCTAssertEqual(GridOrientation.identity.rotated(around: axis, quarters: 1).originOffset(size: SIMD3(repeating: 1)), .zero)
        }
    }

    func testGridOrientationPreservesEveryCellAndTypedBlockNBTThroughAllAxes() throws {
        let size = SIMD3(2, 3, 5)
        let position = BlockPosition(x: 1, y: 2, z: 3)
        let data: NBT = .compound([
            "id": .string("minecraft:chest"), "x": .int(1), "y": .int(2), "z": .int(3), "Custom": .long(9_007_199_254_740_993), "Items": .list(type: 10, []),
        ])
        let palette = (0..<30).map { BlockState(name: "test:cell_\($0)", properties: [:]) }
        let source = BlockClipboard(
            dataVersion: 3955, size: size, palette: palette, indices: (0..<30).map(UInt32.init), objects: [.init(position: position, data: data)])
        for axis in BlockAxis.allCases {
            var current = source
            for _ in 0..<4 { current = try current.transformed(BlockTransform(axis: axis, mirror: false)) }
            XCTAssertEqual(current.size, source.size)
            XCTAssertEqual(current.palette, source.palette)
            XCTAssertEqual(current.indices, source.indices)
            XCTAssertEqual(current.objects, source.objects)
            let rotation = GridOrientation.identity.rotated(around: axis, quarters: 1)
            let changed = try source.transformed(BlockTransform(axis: axis, mirror: false))
            XCTAssertEqual(changed.indices.sorted(), source.indices.sorted())
            XCTAssertEqual(changed.objects[0].data["Custom"], data["Custom"])
            XCTAssertEqual(changed.objects[0].data["Items"], data["Items"])
            let pivot = SIMD3<Double>(rotation.originOffset(size: size)) + rotation.pivot(size: size)
            XCTAssertEqual(pivot, GridOrientation.identity.pivot(size: size))
        }
    }
}
