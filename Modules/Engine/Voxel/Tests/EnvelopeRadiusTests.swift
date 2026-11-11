import Synchronization
import Voxel
import XCTest

final class EnvelopeRadiusTests: XCTestCase {
    private func reference(_ solid: [Bool], size: SIMD3<Int>, minimum: Double, maximum: Double) -> Double {
        let plane = size.x * size.z
        let heights = solid.indices.filter { solid[$0] }.map { Double($0 / plane) }.sorted()
        guard !heights.isEmpty else { return minimum }
        func quantile(_ q: Double) -> Double {
            let position = q * Double(heights.count - 1)
            let lower = Int(floor(position))
            let fraction = position - Double(lower)
            guard lower + 1 < heights.count else { return heights[lower] }
            let a = heights[lower]
            let b = heights[lower + 1]
            return fraction >= 0.5 ? b - (b - a) * (1 - fraction) : a + (b - a) * fraction
        }
        let footprint = Set(solid.indices.filter { solid[$0] }.map { $0 % plane })
        let height = max(1, quantile(0.95) - quantile(0.05) + 1)
        let radius = sqrt(Double(footprint.count) / Double.pi)
        return (min(maximum, max(minimum, 2.5 + 1.2 * log1p(sqrt(radius * height) / 6))) * 2).rounded(.toNearestOrEven) / 2
    }

    func testHistogramPreservesInterpolatedQuantilesClampingAndRoundingAcrossShapes() throws {
        var random: UInt64 = 3955
        for size in [SIMD3(1, 1, 1), SIMD3(1, 127, 1), SIMD3(127, 1, 1), SIMD3(3, 7, 5), SIMD3(17, 9, 2), SIMD3(4, 64, 3)] {
            let count = size.x * size.y * size.z
            for sample in 0..<64 {
                let solid = (0..<count).map { index in
                    random = random &* 6_364_136_223_846_793_005 &+ 1
                    return index == 0 || random % UInt64(sample + 2) == 0
                }
                for (minimum, maximum) in [(3.0, 6.5), (1.0, 20.0), (5.0, 5.0)] {
                    XCTAssertEqual(
                        try StructureEnvelope.adaptiveCavernRadius(solid, size: size, minimum: minimum, maximum: maximum),
                        reference(solid, size: size, minimum: minimum, maximum: maximum), "\(size), sample \(sample)")
                }
            }
        }
    }

    func testEmptyMaskAndCancellationAtEntryAndDuringTheScan() throws {
        XCTAssertEqual(try StructureEnvelope.adaptiveCavernRadius([false], size: SIMD3(repeating: 1)), 3)
        let solid = Array(repeating: true, count: 32 * 32 * 32)
        for threshold in [1, 3, 7] {
            let calls = Mutex(0)
            XCTAssertThrowsError(
                try StructureEnvelope.adaptiveCavernRadius(
                    solid, size: SIMD3(repeating: 32),
                    check: {
                        if calls.withLock({
                            $0 += 1
                            return $0 == threshold
                        }) {
                            throw CancellationError()
                        }
                    })
            ) { XCTAssertTrue($0 is CancellationError) }
        }
    }
}
