import Foundation
import Voxel
import WorldModel
import XCTest
import simd

final class VoxelRayTraversalTests: XCTestCase {
    func testTraversalMatchesPositiveLengthRayBoxIntersectionsInAllOctants() throws {
        for origin in [SIMD3<Double>(0.5, 0.5, 0.5), .zero, SIMD3(-1, 0.25, 1), SIMD3(0, 1, 0.5)] {
            for x in -1...1 {
                for y in -1...1 {
                    for z in -1...1 where x != 0 || y != 0 || z != 0 {
                        let direction = simd_normalize(SIMD3<Double>(Double(x), Double(y), Double(z)))
                        let limit = 3.25
                        var traversal = try XCTUnwrap(VoxelRayTraversal(origin: origin, direction: direction, maximumDistance: limit))
                        var cells: [VoxelRayTraversal.Cell] = []
                        while let cell = traversal.next() { cells.append(cell) }
                        var expected = Set<BlockPosition>()
                        for a in -5...5 {
                            for b in -5...5 {
                                for c in -5...5 {
                                    let point = BlockPosition(x: a, y: b, z: c)
                                    if intersects(origin, direction, point, limit: limit) { expected.insert(point) }
                                }
                            }
                        }
                        XCTAssertEqual(Set(cells.map(\.position)), expected, "\(origin) \(direction)")
                        XCTAssertEqual(cells.count, expected.count)
                        XCTAssertEqual(cells.map(\.distance), cells.map(\.distance).sorted())
                        for cell in cells.dropFirst() {
                            XCTAssertEqual(abs(cell.normal.x) + abs(cell.normal.y) + abs(cell.normal.z), 1)
                            XCTAssertLessThanOrEqual(cell.distance, limit)
                        }
                    }
                }
            }
        }
    }

    func testFaceAtMaximumDistanceAndNearlyCoincidentCrossingsRemainDistinct() throws {
        var traversal = try XCTUnwrap(VoxelRayTraversal(origin: SIMD3(repeating: 0.5), direction: SIMD3(1, 0, 0), maximumDistance: 0.5))
        XCTAssertEqual(traversal.next()?.position, .init(x: 0, y: 0, z: 0))
        XCTAssertEqual(traversal.next()?.position, .init(x: 1, y: 0, z: 0))
        XCTAssertNil(traversal.next())
        var near = try XCTUnwrap(VoxelRayTraversal(origin: SIMD3(0.5, 0.5, 0.5), direction: SIMD3(1, 1 + 1e-11, 0), maximumDistance: 1))
        XCTAssertEqual(near.next()?.position, .init(x: 0, y: 0, z: 0))
        XCTAssertEqual(near.next()?.position, .init(x: 0, y: 1, z: 0))
        XCTAssertEqual(near.next()?.position, .init(x: 1, y: 1, z: 0))
    }

    func testInvalidRaysAreRejectedBeforeConvertingCoordinatesToIntegers() {
        for value in [Double.nan, .infinity, -.infinity] {
            XCTAssertNil(VoxelRayTraversal(origin: SIMD3(value, 0, 0), direction: SIMD3(1, 0, 0), maximumDistance: 5))
            XCTAssertNil(VoxelRayTraversal(origin: .zero, direction: SIMD3(value, 0, 0), maximumDistance: 5))
            XCTAssertNil(VoxelRayTraversal(origin: .zero, direction: SIMD3(1, 0, 0), maximumDistance: value))
        }
        XCTAssertNil(VoxelRayTraversal(origin: .zero, direction: .zero, maximumDistance: 5))
        XCTAssertNil(VoxelRayTraversal(origin: .zero, direction: SIMD3(1, 0, 0), maximumDistance: 0))
    }

    private func intersects(_ origin: SIMD3<Double>, _ direction: SIMD3<Double>, _ cell: BlockPosition, limit: Double) -> Bool {
        let lower = cell.vector
        let upper = lower + 1
        var near = -Double.infinity
        var far = Double.infinity
        for axis in 0..<3 {
            if direction[axis] == 0 {
                if origin[axis] < lower[axis] || origin[axis] >= upper[axis] { return false }
            } else {
                let a = (lower[axis] - origin[axis]) / direction[axis]
                let b = (upper[axis] - origin[axis]) / direction[axis]
                near = max(near, min(a, b))
                far = min(far, max(a, b))
            }
        }
        return far > max(0, near) && max(0, near) <= limit
    }
}
