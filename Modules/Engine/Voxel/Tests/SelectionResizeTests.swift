import Voxel
import WorldModel
import XCTest

final class SelectionResizeTests: XCTestCase {
    func testEveryGripPreservesItsOppositeBoundaryAndCornerIdentity() {
        for a in [BlockPosition(x: -8, y: 4, z: -9), BlockPosition(x: 7, y: 12, z: 6)] {
            let b = a.x < 0 ? BlockPosition(x: 7, y: 12, z: 6) : BlockPosition(x: -8, y: 4, z: -9)
            for grip in SelectionResize.Grip.all {
                let model = SelectionResize(a: a, b: b, grip: grip)
                let result = model.resized(by: SIMD3(2, 2, 2))
                let before = BlockSelection(a, b)
                let after = BlockSelection(result.a, result.b)
                for axis in 0..<3 {
                    if grip.sides[axis] <= 0 { XCTAssertEqual(after.upper.vector[axis], before.upper.vector[axis]) }
                    if grip.sides[axis] >= 0 { XCTAssertEqual(after.lower.vector[axis], before.lower.vector[axis]) }
                }
                XCTAssertEqual(result.a.x < result.b.x, a.x < b.x)
            }
        }
    }
    func testCrossingClampsToOneBlockAndCoordinatesCannotOverflow() {
        let a = BlockPosition(x: -3, y: -64, z: 8)
        let b = BlockPosition(x: 5, y: 20, z: 12)
        let collapsed = SelectionResize(a: a, b: b, grip: .init(-1, 1, 0)).resized(by: SIMD3(100, -100, 0))
        XCTAssertEqual(BlockSelection(collapsed.a, collapsed.b).dimensions, SIMD3(1, 1, 5))
        let extreme = SelectionResize(a: a, b: b, grip: .init(-1, 1, 1)).resized(by: SIMD3(Int.min, Int.max, Int.max))
        XCTAssertNoThrow(try BlockSelection(extreme.a, extreme.b).validateRange())
        let single = SelectionResize(a: a, b: a, grip: .init(-1, 1, 0)).resized(by: SIMD3(-2, 3, 0))
        XCTAssertEqual(single.a, BlockPosition(x: -5, y: -64, z: 8))
        XCTAssertEqual(single.b, BlockPosition(x: -3, y: -61, z: 8))
    }

    func testEveryHeightGripUsesTheActualDimensionRange() {
        for range in [-64...319, 0...255, -128...127] {
            let a = BlockPosition(x: 2, y: range.lowerBound + 2, z: 3)
            let b = BlockPosition(x: 5, y: range.upperBound - 2, z: 8)
            for grip in SelectionResize.Grip.all where grip.sides.y != 0 {
                let offset = grip.sides.y < 0 ? Int.min : Int.max
                let changed = SelectionResize(a: a, b: b, grip: grip, height: range).resized(by: SIMD3(0, offset, 0))
                let bounds = BlockSelection(changed.a, changed.b)
                XCTAssertGreaterThanOrEqual(bounds.lower.y, range.lowerBound)
                XCTAssertLessThanOrEqual(bounds.upper.y, range.upperBound)
                XCTAssertEqual(grip.sides.y < 0 ? bounds.lower.y : bounds.upper.y, grip.sides.y < 0 ? range.lowerBound : range.upperBound)
            }
        }
    }
}
