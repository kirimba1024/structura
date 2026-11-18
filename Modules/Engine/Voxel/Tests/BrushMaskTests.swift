import Voxel
import WorldModel
import XCTest

final class BrushMaskTests: XCTestCase {

    func testRadiusOneMasksHaveExactlyTheKnownCells() throws {
        let sphere: [SIMD3<Int>] = [.zero, SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]
        let box: [SIMD3<Int>] = [
            SIMD3(-1, -1, -1), SIMD3(0, -1, -1), SIMD3(1, -1, -1), SIMD3(-1, -1, 0), SIMD3(0, -1, 0), SIMD3(1, -1, 0), SIMD3(-1, -1, 1), SIMD3(0, -1, 1),
            SIMD3(1, -1, 1),
            SIMD3(-1, 0, -1), SIMD3(0, 0, -1), SIMD3(1, 0, -1), SIMD3(-1, 0, 0), SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(-1, 0, 1), SIMD3(0, 0, 1),
            SIMD3(1, 0, 1),
            SIMD3(-1, 1, -1), SIMD3(0, 1, -1), SIMD3(1, 1, -1), SIMD3(-1, 1, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0), SIMD3(-1, 1, 1), SIMD3(0, 1, 1),
            SIMD3(1, 1, 1),
        ]
        let disks: [(BlockAxis, [SIMD3<Int>])] = [
            (.x, [.zero, SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]),
            (.y, [.zero, SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]),
            (.z, [.zero, SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0)]),
        ]
        let cases =
            [(BrushSettings(radius: 1, shape: .sphere), sphere), (BrushSettings(radius: 1, shape: .box), box)]
            + disks.map { (BrushSettings(radius: 1, shape: .disk, axis: $0.0), $0.1) }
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
}
