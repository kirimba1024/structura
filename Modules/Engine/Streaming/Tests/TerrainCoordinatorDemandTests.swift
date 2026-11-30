import Assets
import Foundation
import Meshing
import WorldModel
import XCTest

@testable import Streaming

final class TerrainCoordinatorDemandTests: XCTestCase {
    func testChangingCenterKeepsTheExactRequestOrderAndRetainedColumns() async {
        let positions: [SIMD3<Double>] = [
            SIMD3(8, 80, 8), SIMD3(-0.5, 12, 16), SIMD3(-16.001, 240, -32),
            SIMD3(29_999_984.5, 80, -29_999_983.125), SIMD3(-29_999_985.25, 80, 29_999_983.5), SIMD3(8, 80, 8),
        ]
        for radius in [0, 31, 512] {
            let destination = RetainingTerrainDestination()
            let coordinator = TerrainCoordinator(
                world: URL(fileURLWithPath: "/in-memory-terrain-demand"), materials: MaterialLibrary(textures: [], layers: [:]),
                renderer: destination, radius: radius
            ) { _ in }
            for position in positions {
                await coordinator.update(position: position)
                let center = TerrainCoordinator.center(at: position)
                let centered = SIMD3(Double(center.x * 16 + 8), position.y, Double(center.z * 16 + 8))
                let expected = TerrainCoordinator.addresses(around: centered, radius: radius)
                let expectedRetention = Set(TerrainCoordinator.addresses(around: position, radius: radius + 32)).union(expected)
                let requested = await coordinator.requested
                let retained = await destination.retained
                XCTAssertEqual(requested, expected)
                XCTAssertEqual(retained, expectedRetention)
            }
            let statistics = await coordinator.statistics()
            XCTAssertEqual(statistics.readCount, 0)
            await coordinator.finish()
        }
    }
}

private actor RetainingTerrainDestination: TerrainDestination {
    private(set) var retained: Set<ColumnAddress> = []

    func install(_: [TerrainPacket], removing _: Set<ColumnAddress>, documentRevision _: UInt64) -> UInt64? { nil }

    func invalidate(_: Set<ColumnAddress>, documentRevision _: UInt64) {}

    func retain(_ addresses: Set<ColumnAddress>, revision _: UInt64) -> Set<ColumnAddress> {
        retained = addresses
        return addresses
    }
}
