import Meshing
import Voxel
import WorldModel
import XCTest

final class BlockRayPlacementTests: XCTestCase {
    func testEveryEdgeAndCornerHitPlacesAcrossOneFaceWithAnExplicitSurface() async throws {
        let target = BlockPosition(x: 8, y: 8, z: 8)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[target.index] = 1
        let page = SectionPage(y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        for x in -1...1 {
            for y in -1...1 {
                for z in -1...1 where x != 0 || y != 0 || z != 0 {
                    let direction = SIMD3<Double>(Double(x), Double(y), Double(z))
                    let ray = BlockRay(origin: target.vector + 0.5 - direction, direction: direction)
                    let traced = try await ray.hit { _ in column }
                    let placed = try await ray.brushHit(placing: true, planeY: nil, inside: nil) { _ in column }
                    let hit = try XCTUnwrap(traced)
                    let placement = try XCTUnwrap(placed)
                    XCTAssertEqual(hit.position, target)
                    let delta = placement.position - target
                    XCTAssertEqual(abs(delta.x) + abs(delta.y) + abs(delta.z), 1)
                    XCTAssertEqual(SIMD3(delta.x, delta.y, delta.z), hit.normal)
                    XCTAssertNotNil(placement.placement)
                    XCTAssertEqual(placement.placement?.normal.vector, hit.normal)
                    let point = ray.surfacePoint(hit)
                    for axis in 0..<3 {
                        XCTAssertGreaterThanOrEqual(point[axis], target.vector[axis])
                        XCTAssertLessThanOrEqual(point[axis], target.vector[axis] + 1)
                    }
                }
            }
        }
    }
}
