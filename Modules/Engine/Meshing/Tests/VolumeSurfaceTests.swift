import Meshing
import WorldModel
import XCTest
import simd

final class VolumeSurfaceTests: XCTestCase {
    func testExposedFacesPreserveExactAreaWithoutInternalVoxelFaces() throws {
        let points = try VolumeOverlay.surface([Bool](repeating: true, count: 8 * 4 * 6), size: SIMD3(8, 4, 6))
        XCTAssertEqual(points.count, 216)
        XCTAssertEqual(area(points), 208, accuracy: 0.001)
        for i in stride(from: 0, to: points.count, by: 3) {
            let a = SIMD3(points[i].x, points[i].y, points[i].z)
            let b = SIMD3(points[i + 1].x, points[i + 1].y, points[i + 1].z)
            let c = SIMD3(points[i + 2].x, points[i + 2].y, points[i + 2].z)
            let face = Int(points[i].w)
            var normal = SIMD3<Float>.zero
            normal[face / 2] = face & 1 == 1 ? 1 : -1
            XCTAssertGreaterThan(simd_dot(simd_cross(b - a, c - a), normal), 0)
        }
    }

    func testSectionBuildsAClosedCapAtTheExactBlockBoundary() throws {
        let mask = [Bool](repeating: true, count: 8 * 4 * 6)
        for reversed in [false, true] {
            let points = try VolumeOverlay.surface(mask, size: SIMD3(8, 4, 6), section: .init(axis: 1, position: 2, reversed: reversed))
            XCTAssertEqual(area(points), 152, accuracy: 0.001)
            let cap = stride(from: 0, to: points.count, by: 3).filter {
                points[$0].w == (reversed ? 2 : 3) && points[$0].y == 2
            }.flatMap { Array(points[$0..<($0 + 3)]) }
            XCTAssertEqual(area(cap), 48, accuracy: 0.001)
            XCTAssertTrue(points.allSatisfy { reversed ? $0.y >= 2 : $0.y <= 2 })
        }
        XCTAssertTrue(try VolumeOverlay.surface(mask, size: SIMD3(8, 4, 6), section: .init(axis: 1, position: 0)).isEmpty)
    }

    func testInvalidInputBudgetAndCancellationAreVisibleFailures() throws {
        XCTAssertThrowsError(try VolumeOverlay.surface([true], size: SIMD3(2, 1, 1)))
        XCTAssertThrowsError(try VolumeOverlay.surface([true], size: SIMD3(repeating: 1), maximumPoints: 5))
        XCTAssertThrowsError(try VolumeOverlay.surface([true], size: SIMD3(repeating: 1), check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func area(_ points: [SIMD4<Float>]) -> Float {
        stride(from: 0, to: points.count, by: 3).reduce(0) { value, i in
            let a = SIMD3(points[i].x, points[i].y, points[i].z)
            let b = SIMD3(points[i + 1].x, points[i + 1].y, points[i + 1].z)
            let c = SIMD3(points[i + 2].x, points[i + 2].y, points[i + 2].z)
            return value + simd_length(simd_cross(b - a, c - a)) / 2
        }
    }
}
