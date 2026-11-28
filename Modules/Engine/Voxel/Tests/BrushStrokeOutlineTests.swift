import Foundation
import Voxel
import WorldModel
import XCTest

final class BrushStrokeOutlineTests: XCTestCase {
    func testVolumeKeepsAllTwelveCubeEdgesAtLargeAndNegativeCoordinates() throws {
        let cell = BlockPosition(x: 29_999_000, y: -32, z: -29_999_000)
        let outline = try XCTUnwrap(BrushStrokeOutline.build([cell], shape: .volume, erase: true))
        XCTAssertEqual(outline.origin, cell)
        XCTAssertEqual(outline.shape, .volume)
        XCTAssertTrue(outline.erase)
        XCTAssertFalse(outline.simplified)
        XCTAssertEqual(outline.lines.count, 24)
        var expected = Set<Set<SIMD3<Int>>>()
        for axis in 0..<3 {
            for corner in 0..<8 where corner & (1 << axis) == 0 {
                let a = SIMD3(corner & 1, corner >> 1 & 1, corner >> 2 & 1)
                var b = a
                b[axis] += 1
                expected.insert([a, b])
            }
        }
        let points = outline.lines.map { SIMD3(Int($0.x), Int($0.y), Int($0.z)) }
        XCTAssertEqual(Set(stride(from: 0, to: points.count, by: 2).map { Set([points[$0], points[$0 + 1]]) }), expected)
    }

    func testVolumeOmitsFlatSeamsAndKeepsTheInsideEdgeOfAStep() throws {
        let cells: Set<BlockPosition> = [.zero, .init(x: 1, y: 0, z: 0), .init(x: 0, y: 1, z: 0)]
        let outline = try XCTUnwrap(BrushStrokeOutline.build(cells, shape: .volume, erase: true))
        let edges = segments(outline)
        XCTAssertEqual(outline.lines.count, 44)
        XCTAssertEqual(edges.count, 22)
        XCTAssertFalse(edges.contains([SIMD3(1, 0, 0), SIMD3(1, 0, 1)]))
        XCTAssertFalse(edges.contains([SIMD3(1, 0, 0), SIMD3(1, 1, 0)]))
        XCTAssertFalse(edges.contains([SIMD3(0, 1, 0), SIMD3(0, 1, 1)]))
        XCTAssertTrue(edges.contains([SIMD3(1, 1, 0), SIMD3(1, 1, 1)]))
        XCTAssertTrue(edges.contains([SIMD3(2, 1, 0), SIMD3(2, 1, 1)]))
    }

    func testVolumeKeepsOneEdgeWhenTwoCellsOnlyTouchAlongIt() throws {
        let cells: Set<BlockPosition> = [.zero, .init(x: 1, y: 1, z: 0)]
        let outline = try XCTUnwrap(BrushStrokeOutline.build(cells, shape: .volume))
        let edges = segments(outline)
        XCTAssertEqual(outline.lines.count, 46)
        XCTAssertEqual(edges.count, 23)
        XCTAssertTrue(edges.contains([SIMD3(1, 1, 0), SIMD3(1, 1, 1)]))
    }

    func testMaximumBoxSharesItsTwelveOutsideEdgesWithHoverWithoutFallingBack() throws {
        let width = BrushSettings.widthRange.upperBound
        let settings = BrushSettings(width: width, shape: .box)
        let cells = Set(settings.offsets.map { BlockPosition(x: $0.x, y: $0.y, z: $0.z) })
        let outline = try XCTUnwrap(BrushStrokeOutline.build(cells, shape: .volume, erase: true))
        let hover = BrushFootprint.lines(settings)
        XCTAssertFalse(outline.simplified)
        XCTAssertEqual(outline.columns, width * width)
        XCTAssertEqual(outline.lines.count, 12 * width * 2)
        XCTAssertEqual(edges(hover, origin: .zero), segments(outline))
        let bounds = try XCTUnwrap(cells.map(\.x).min())
        for axis in 0..<3 {
            XCTAssertEqual(hover.map { $0[axis] }.min(), Float(bounds))
            XCTAssertEqual(hover.map { $0[axis] }.max(), Float(bounds + width))
        }
    }

    func testVolumePreservesSeparateHeightsInTheSameColumnAndBoundsItsFallback() throws {
        let cells: Set<BlockPosition> = [.init(x: -1, y: 2, z: 0), .init(x: -1, y: 5, z: 0)]
        let outline = try XCTUnwrap(BrushStrokeOutline.build(cells, shape: .volume))
        XCTAssertEqual(Set(outline.lines.map { Int($0.y) + outline.origin.y }), [2, 3, 5, 6])
        XCTAssertEqual(outline.lines.count, 48)
        let large = Set(
            (0..<128).flatMap { z in
                (0..<128).compactMap { x in
                    (x + z).isMultiple(of: 2) ? BlockPosition(x: x - 64, y: (x + z) % 5, z: z - 64) : nil
                }
            })
        let bounds = try XCTUnwrap(BrushStrokeOutline.build(large, shape: .volume, erase: true))
        XCTAssertTrue(bounds.simplified)
        XCTAssertTrue(bounds.erase)
        XCTAssertEqual(bounds.footprint, Set(large.map { SIMD2($0.x, $0.z) }))
        XCTAssertEqual(bounds.lines.count, 24)
        XCTAssertEqual(Set(bounds.lines.map(\.y)), [0, 5])
        XCTAssertLessThanOrEqual(bounds.byteCount, BrushStrokeOutline.pointLimit * 16)
        XCTAssertThrowsError(try BrushStrokeOutline.build(cells, shape: .volume, check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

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
        edges(outline.lines, origin: outline.origin)
    }

    private func edges(_ lines: [SIMD4<Float>], origin: BlockPosition) -> Set<Set<SIMD3<Int>>> {
        let points = lines.map { SIMD3(Int($0.x) + origin.x, Int($0.y) + origin.y, Int($0.z) + origin.z) }
        return Set(stride(from: 0, to: points.count, by: 2).map { Set([points[$0], points[$0 + 1]]) })
    }
}
