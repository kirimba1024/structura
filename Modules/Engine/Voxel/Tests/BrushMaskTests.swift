import Voxel
import WorldModel
import XCTest

final class BrushMaskTests: XCTestCase {

    func testWidthThreeMasksHaveExactlyTheKnownCells() throws {
        let box: [SIMD3<Int>] = [
            SIMD3(-1, -1, -1), SIMD3(0, -1, -1), SIMD3(1, -1, -1), SIMD3(-1, -1, 0), SIMD3(0, -1, 0), SIMD3(1, -1, 0), SIMD3(-1, -1, 1), SIMD3(0, -1, 1),
            SIMD3(1, -1, 1),
            SIMD3(-1, 0, -1), SIMD3(0, 0, -1), SIMD3(1, 0, -1), SIMD3(-1, 0, 0), SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(-1, 0, 1), SIMD3(0, 0, 1),
            SIMD3(1, 0, 1),
            SIMD3(-1, 1, -1), SIMD3(0, 1, -1), SIMD3(1, 1, -1), SIMD3(-1, 1, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0), SIMD3(-1, 1, 1), SIMD3(0, 1, 1),
            SIMD3(1, 1, 1),
        ]
        let sphere = box.filter { $0.x == 0 || $0.y == 0 || $0.z == 0 }
        XCTAssertEqual(sphere.count, 19)
        let disks = BlockAxis.allCases.map { axis in (axis, box.filter { $0[axis.index] == 0 }) }
        let cases =
            [(BrushSettings(width: 3, shape: .sphere), sphere), (BrushSettings(width: 3, shape: .box), box)]
            + disks.map { (BrushSettings(width: 3, shape: .disk, axis: $0.0), $0.1) }
        for (settings, expected) in cases {
            XCTAssertEqual(settings.offsets.count, expected.count, "\(settings)")
            XCTAssertEqual(Set(settings.offsets), Set(expected), "\(settings)")
            let center = BlockPosition(x: -17, y: 31, z: 8)
            var stroke = BrushStroke(settings: settings)
            try stroke.append(center)
            let cells = Set(expected.map { BlockPosition(x: center.x + $0.x, y: center.y + $0.y, z: center.z + $0.z) })
            XCTAssertEqual(stroke.cells, cells, "\(settings)")
        }
    }

    func testWidthTwoHasEightSolidCellsAndFourCellsInEachFlatOrientation() throws {
        let cube: Set<SIMD3<Int>> = [
            SIMD3(-1, -1, -1), SIMD3(0, -1, -1), SIMD3(-1, 0, -1), SIMD3(0, 0, -1),
            SIMD3(-1, -1, 0), SIMD3(0, -1, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, 0),
        ]
        for shape in [BrushShape.sphere, .box] {
            XCTAssertEqual(Set(BrushSettings(width: 2, shape: shape).offsets), cube)
        }
        for axis in BlockAxis.allCases {
            let plane = cube.filter { $0[axis.index] == 0 }
            XCTAssertEqual(plane.count, 4)
            for shape in [BrushShape.disk, .square, .cylinder] {
                XCTAssertEqual(Set(BrushSettings(width: 2, shape: shape, axis: axis).offsets), plane)
            }
        }
    }
}
