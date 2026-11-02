import Meshing
import Voxel
import WorldModel
import XCTest

final class BlockRayProjectionTests: XCTestCase {
    func testTheSixFacesKeepTheirPlacementSide() throws {
        let cases: [(SIMD3<Int>, SIMD3<Double>, SIMD3<Double>, BlockPosition)] = [
            (SIMD3(1, 0, 0), SIMD3(10, 2.5, 3.5), SIMD3(-1, 0, 0), .init(x: 1, y: 2, z: 3)),
            (SIMD3(-1, 0, 0), SIMD3(-10, 2.5, 3.5), SIMD3(1, 0, 0), .init(x: -1, y: 2, z: 3)),
            (SIMD3(0, 1, 0), SIMD3(2.5, 10, 3.5), SIMD3(0, -1, 0), .init(x: 2, y: 1, z: 3)),
            (SIMD3(0, -1, 0), SIMD3(2.5, -10, 3.5), SIMD3(0, 1, 0), .init(x: 2, y: -1, z: 3)),
            (SIMD3(0, 0, 1), SIMD3(2.5, 3.5, 10), SIMD3(0, 0, -1), .init(x: 2, y: 3, z: 1)),
            (SIMD3(0, 0, -1), SIMD3(2.5, 3.5, -10), SIMD3(0, 0, 1), .init(x: 2, y: 3, z: -1)),
        ]
        for (normal, origin, direction, expected) in cases {
            let ray = BlockRay(origin: origin, direction: direction)
            let hit = try XCTUnwrap(ray.projectedHit(on: .init(position: .zero, normal: normal)))
            XCTAssertEqual(hit.position + hit.normal, expected)
        }
    }

    func testParallelBackwardTooFarAndInvalidInputsHaveNoPrediction() {
        let surface = BlockRay.Hit(position: .zero, normal: SIMD3(0, 1, 0))
        for (origin, direction) in [
            (SIMD3<Double>(2, 10, 2), SIMD3<Double>(1, 0, 0)), (SIMD3(2, 10, 2), SIMD3(0, 1, 0)), (SIMD3(2, 1000, 2), SIMD3(0, -1, 0)),
            (SIMD3(.nan, 10, 2), SIMD3(0, -1, 0)),
        ] {
            XCTAssertNil(BlockRay(origin: origin, direction: direction).projectedHit(on: surface))
        }
        let ray = BlockRay(origin: SIMD3(2, 10, 2), direction: SIMD3(0, -1, 0))
        XCTAssertNil(ray.projectedHit(on: .init(position: .zero, normal: .zero)))
        XCTAssertNil(ray.projectedHit(on: .init(position: .zero, normal: SIMD3(0, Int.min, 0))))
        var outside = BlockRay(origin: SIMD3(2, 2050, 2), direction: SIMD3(0, -1, 0))
        outside.maximumDistance = 4096
        XCTAssertNil(outside.projectedHit(on: surface))
    }

    func testBoundsVisibilityAndWorldCoordinatesStayExplicit() throws {
        let surface = BlockRay.Hit(position: .init(x: -29_999_983, y: 0, z: 0), normal: SIMD3(-1, 0, 0))
        let ray = BlockRay(origin: SIMD3(-29_999_990, 2.5, 29_999_981.5), direction: SIMD3(1, 0, 0))
        let hit = try XCTUnwrap(ray.projectedHit(on: surface))
        XCTAssertEqual(hit.position + hit.normal, .init(x: -29_999_984, y: 2, z: 29_999_981))
        var clipped = ray
        clipped.visible = { _ in false }
        XCTAssertNil(clipped.projectedHit(on: surface))
        clipped.visible = nil
        clipped.bounds = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        XCTAssertNil(clipped.projectedHit(on: surface))
    }
}
