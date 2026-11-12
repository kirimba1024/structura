import Foundation
import WorldModel
import XCTest

final class BlockPositionTests: XCTestCase {
    func testFractionalCoordinatesUseTheContainingCellOnBothSidesOfZeroAndSections() throws {
        let cases: [(SIMD3<Double>, BlockPosition)] = [
            (SIMD3(0.99, -0.01, -16), .init(x: 0, y: -1, z: -16)),
            (SIMD3(-16.01, -2047.01, 16.99), .init(x: -17, y: -2048, z: 16)),
            (SIMD3(-0.0, 0.0, -0.0), .zero),
            (SIMD3(15.99, 16, -15.99), .init(x: 15, y: 16, z: -16)),
        ]
        for (point, expected) in cases {
            XCTAssertEqual(BlockPosition.containingIfValid(point), expected)
            XCTAssertEqual(try BlockPosition.containing(point), expected)
        }
    }

    func testWorldFacesKeepTheirOriginalInclusiveAndExclusiveLimits() throws {
        let lower = Double(CoordinateLimits.horizontal.lowerBound)
        let upper = Double(CoordinateLimits.horizontal.upperBound)
        let bottom = Double(CoordinateLimits.height.lowerBound)
        let top = Double(CoordinateLimits.height.upperBound)
        let cases: [(SIMD3<Double>, BlockPosition)] = [
            (SIMD3(lower, bottom, upper), .init(x: Int(lower), y: Int(bottom), z: Int(upper))),
            (SIMD3(upper, top.nextDown, lower), .init(x: Int(upper), y: Int(top) - 1, z: Int(lower))),
            (SIMD3(upper.nextDown, bottom.nextUp, lower.nextUp), .init(x: Int(upper) - 1, y: Int(bottom), z: Int(lower))),
        ]
        for (point, expected) in cases {
            XCTAssertEqual(BlockPosition.containingIfValid(point), expected)
            XCTAssertEqual(try BlockPosition.containing(point), expected)
            XCTAssertNoThrow(try BlockSelection(expected, expected).validateRange())
        }
        for point in [
            SIMD3(lower.nextDown, 0, 0), SIMD3(upper.nextUp, 0, 0), SIMD3(0, 0, lower.nextDown),
            SIMD3(0, 0, upper.nextUp), SIMD3(0, bottom.nextDown, 0), SIMD3(0, top, 0),
        ] {
            assertRejected(point)
        }
    }

    func testNonfiniteAndExtremeCoordinatesAreRejectedBeforeIntegerConversion() {
        for axis in 0..<3 {
            for value in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -.greatestFiniteMagnitude] {
                var point = SIMD3<Double>.zero
                point[axis] = value
                assertRejected(point)
            }
        }
    }

    private func assertRejected(_ point: SIMD3<Double>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(BlockPosition.containingIfValid(point), file: file, line: line)
        XCTAssertThrowsError(try BlockPosition.containing(point), file: file, line: line) { error in
            XCTAssertEqual(error.localizedDescription, "Keep coordinates inside the supported world range", file: file, line: line)
        }
    }
}
