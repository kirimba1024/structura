import Foundation
import Voxel
import WorldModel
import XCTest

final class BrushStrokeOutlineTests: XCTestCase {
    func testDiskAndSquareKeepTheWholeBentRevisitedFootprintAcrossChunkBoundaries() throws {
        for shape in [BrushShape.disk, .square] {
            var stroke = BrushStroke(settings: BrushSettings(radius: 2, shape: shape))
            for point in [BlockPosition(x: 13, y: -3, z: -17), .init(x: 19, y: -3, z: -17), .init(x: 19, y: -3, z: -11), .init(x: 13, y: -3, z: -17)] {
                try stroke.append(point)
                let outline = try XCTUnwrap(BrushStrokeOutline.build(stroke.cells))
                let cells = Set(stroke.cells.map { SIMD2($0.x, $0.z) })
                XCTAssertEqual(outline.footprint, cells)
                XCTAssertFalse(outline.simplified)
                var expected = Set<Set<SIMD3<Int>>>()
                for p in cells {
                    let candidates: [(SIMD2<Int>, SIMD3<Int>, SIMD3<Int>)] = [
                        (p &+ SIMD2(-1, 0), SIMD3(p.x, -2, p.y), SIMD3(p.x, -2, p.y + 1)),
                        (p &+ SIMD2(1, 0), SIMD3(p.x + 1, -2, p.y), SIMD3(p.x + 1, -2, p.y + 1)),
                        (p &+ SIMD2(0, -1), SIMD3(p.x, -2, p.y), SIMD3(p.x + 1, -2, p.y)),
                        (p &+ SIMD2(0, 1), SIMD3(p.x, -2, p.y + 1), SIMD3(p.x + 1, -2, p.y + 1)),
                    ]
                    for (neighbor, a, b) in candidates where !cells.contains(neighbor) { expected.insert([a, b]) }
                }
                XCTAssertEqual(segments(outline), expected)
            }
        }
    }

    func testOverlappingHeightsUseOneColumnAndKeepBothSidesOfAStepVisible() throws {
        let cells: Set<BlockPosition> = [.init(x: -1, y: 2, z: 0), .init(x: -1, y: 5, z: 0), .init(x: 0, y: 2, z: 0)]
        let outline = try XCTUnwrap(BrushStrokeOutline.build(cells))
        XCTAssertEqual(outline.columns, 2)
        let edges = segments(outline)
        XCTAssertTrue(edges.contains([SIMD3(0, 6, 0), SIMD3(0, 6, 1)]))
        XCTAssertTrue(edges.contains([SIMD3(0, 3, 0), SIMD3(0, 3, 1)]))
        XCTAssertFalse(outline.lines.contains { $0.y < 1 })
    }

    func testLargeJaggedFootprintUsesExplicitBoundsWithoutDroppingColumnsOrExceedingTheBufferBudget() throws {
        let cells = Set(
            (0..<128).flatMap { z in
                (0..<128).compactMap { x in
                    (x + z) % 2 == 0 ? BlockPosition(x: x - 64, y: (x + z) % 5, z: z - 64) : nil
                }
            })
        let outline = try XCTUnwrap(BrushStrokeOutline.build(cells))
        XCTAssertTrue(outline.simplified)
        XCTAssertEqual(outline.footprint, Set(cells.map { SIMD2($0.x, $0.z) }))
        XCTAssertEqual(outline.lines.count, 8)
        XCTAssertEqual(outline.lines.map(\.x).min(), 0)
        XCTAssertEqual(outline.lines.map(\.x).max(), 128)
        XCTAssertEqual(outline.lines.map(\.z).min(), 0)
        XCTAssertEqual(outline.lines.map(\.z).max(), 128)
        XCTAssertEqual(Set(outline.lines.map(\.y)), [5])
        XCTAssertLessThanOrEqual(outline.byteCount, BrushStrokeOutline.pointLimit * 16)
    }

    func testEmptyAndCancelledBuildsDoNotProduceAnOutline() throws {
        XCTAssertNil(try BrushStrokeOutline.build([]))
        XCTAssertThrowsError(try BrushStrokeOutline.build([.zero], check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func segments(_ outline: BrushStrokeOutline) -> Set<Set<SIMD3<Int>>> {
        let points = outline.lines.map { SIMD3(Int($0.x) + outline.origin.x, Int($0.y) + outline.origin.y, Int($0.z) + outline.origin.z) }
        return Set(stride(from: 0, to: points.count, by: 2).map { Set([points[$0], points[$0 + 1]]) })
    }
}
