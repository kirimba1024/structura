import Atlas
import AtlasCore
import XCTest

final class WorldAtlasTilePlanTests: XCTestCase {
    func testZoomAroundBoundaryDoesNotOscillateOrReducePhysicalResolution() throws {
        let available = try tiles()
        var level: Int? = 2
        for index in 0..<100 {
            let scale = index.isMultiple(of: 2) ? 7.8 : 8.2
            let plan = WorldAtlasTilePlan(
                available: available, viewport: .init(blocksPerPoint: scale), size: .init(304, 304), displayScale: 1, previousLevel: level)
            XCTAssertEqual(plan.level, 2)
            XCTAssertLessThanOrEqual(Double(try XCTUnwrap(plan.keys.first).step), scale)
            level = plan.level
        }
        let coarse = WorldAtlasTilePlan(
            available: available, viewport: .init(blocksPerPoint: 9.3), size: .init(304, 304), displayScale: 1, previousLevel: level)
        XCTAssertEqual(coarse.level, 3)
        let finer = WorldAtlasTilePlan(
            available: available, viewport: .init(blocksPerPoint: 9.3), size: .init(304, 304), displayScale: 2, previousLevel: coarse.level)
        XCTAssertEqual(finer.level, 2)
    }

    func testCoarseCoverageAndCenterPriorityStayBoundedAtNegativeCoordinates() throws {
        let available = try tiles()
        let viewport = WorldAtlasViewport(center: .init(-1500, -1200), blocksPerPoint: 4)
        let plan = WorldAtlasTilePlan(available: available, viewport: viewport, size: .init(1440, 860), displayScale: 1, previousLevel: nil)
        XCTAssertLessThanOrEqual(plan.keys.count, 64)
        XCTAssertLessThanOrEqual(plan.keys.count + plan.fallback.count, 128)
        XCTAssertTrue(plan.fallback.allSatisfy { $0.level > plan.level })
        func distance(_ key: AtlasTileKey) -> Double {
            let delta = SIMD2((Double(key.x) + 0.5) * Double(key.span), (Double(key.z) + 0.5) * Double(key.span)) - viewport.center
            return delta.x * delta.x + delta.y * delta.y
        }
        XCTAssertEqual(plan.keys.map(distance), plan.keys.map(distance).sorted())
        XCTAssertTrue(plan.keys.contains { $0.x < 0 && $0.z < 0 })
        let extreme = WorldAtlasTilePlan(
            available: available, viewport: .init(blocksPerPoint: 65536), size: .init(1440, 860), displayScale: 1, previousLevel: nil)
        XCTAssertLessThanOrEqual(extreme.keys.count, 64)
    }

    private func tiles() throws -> [Int: Set<AtlasTileKey>] {
        var values: [Int: Set<AtlasTileKey>] = [:]
        for level in 2...6 {
            for z in -8...7 {
                for x in -8...7 { values[level, default: []].insert(try AtlasTileKey(x: x, z: z, level: level, side: 256)) }
            }
        }
        return values
    }
}
