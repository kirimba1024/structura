import WorldModel
import XCTest

@testable import Voxel

final class TerrainHeightOutlineTests: XCTestCase {
    func testSurfaceBandFoldsMatchVoxelOutlinesForAdditionsAndCuts() throws {
        let targets = [
            TerrainHeightTarget(column: SIMD2(15, -17), before: -32, target: -29),
            TerrainHeightTarget(column: SIMD2(16, -17), before: -32, target: -29),
            TerrainHeightTarget(column: SIMD2(15, -16), before: -31, target: -27),
            TerrainHeightTarget(column: SIMD2(16, -16), before: -29, target: -34),
        ]
        let outline = try XCTUnwrap(TerrainHeightOutline.build(targets))
        let raised = try XCTUnwrap(BrushFootprint.lines(in: cells(targets.dropLast()), origin: outline.origin))
        let lowered = try XCTUnwrap(BrushFootprint.lines(in: cells(targets.suffix(1)), origin: outline.origin))
        XCTAssertEqual(segments(outline.raised), segments(raised))
        XCTAssertEqual(segments(outline.lowered), segments(lowered))
        XCTAssertEqual(outline.origin, .init(x: 15, y: -33, z: -17))
        XCTAssertEqual(Set(outline.raised.map(\.y)), [2, 3, 5, 7])
        XCTAssertEqual(Set(outline.lowered.map(\.y)), [0, 5])
        let points = outline.raised.count + outline.lowered.count
        let kept = try TerrainHeightOutline.build(targets, pointLimit: points)
        XCTAssertEqual(kept?.raised.count, outline.raised.count)
        XCTAssertEqual(kept?.lowered.count, outline.lowered.count)
        XCTAssertNil(try TerrainHeightOutline.build(targets, pointLimit: points - 2))
    }

    private func cells(_ targets: ArraySlice<TerrainHeightTarget>) -> Set<BlockPosition> {
        Set(
            targets.flatMap { target in
                ((min(target.before, target.target) + 1)...max(target.before, target.target)).map {
                    BlockPosition(x: target.column.x, y: $0, z: target.column.y)
                }
            })
    }

    private func segments(_ points: [SIMD4<Float>]) -> Set<Set<SIMD3<Int>>> {
        var result: Set<Set<SIMD3<Int>>> = []
        for index in stride(from: 0, to: points.count, by: 2) {
            let first = points[index]
            let last = points[index + 1]
            let start = SIMD3(Int(first.x), Int(first.y), Int(first.z))
            let end = SIMD3(Int(last.x), Int(last.y), Int(last.z))
            let axis = segmentAxis(start, end)
            for level in min(start[axis], end[axis])..<max(start[axis], end[axis]) {
                var a = start
                a[axis] = level
                var b = a
                b[axis] += 1
                XCTAssertTrue(result.insert([a, b]).inserted)
            }
        }
        return result
    }

    private func segmentAxis(_ a: SIMD3<Int>, _ b: SIMD3<Int>) -> Int {
        let axes = (0..<3).filter { a[$0] != b[$0] }
        XCTAssertEqual(axes.count, 1)
        return axes.first ?? 0
    }
}
