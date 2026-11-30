import Voxel
import WorldModel
import XCTest

final class BrushInputValidationTests: XCTestCase {
    func testInvalidCoordinatesDoNotChangeAnEmptyOrExistingStroke() throws {
        let invalid = [
            BlockPosition(x: Int.min, y: 0, z: 0), .init(x: Int.max, y: 0, z: 0),
            .init(x: 0, y: Int.min, z: 0), .init(x: 0, y: Int.max, z: 0),
            .init(x: 0, y: 0, z: Int.min), .init(x: 0, y: 0, z: Int.max),
            .init(x: 30_000_001, y: 0, z: 0), .init(x: 0, y: 2048, z: 0),
        ]
        for populated in [false, true] {
            var stroke = BrushStroke(radius: 0, round: false)
            if populated { try stroke.append(.init(x: 1, y: 0, z: 1)) }
            let cells = stroke.cells
            let last = stroke.last
            let bounds = stroke.bounds
            for point in invalid {
                XCTAssertThrowsError(try stroke.append(point))
                XCTAssertEqual(stroke.cells, cells)
                XCTAssertEqual(stroke.last, last)
                XCTAssertEqual(stroke.bounds, bounds)
            }
        }
    }

}
