import Foundation
import Synchronization
import Voxel
import WorldModel
import XCTest

final class BrushStrokeTests: XCTestCase {
    func testFirstPointBelongsToTheAcceptedStrokeAndSurvivesContinuationAndCancellation() throws {
        var stroke = BrushStroke(settings: BrushSettings(radius: 0, shape: .disk))
        stroke.limit = BlockSelection(.zero, .zero)
        try stroke.append(.init(x: 10, y: 0, z: 10))
        XCTAssertNil(stroke.first)
        try stroke.append(.zero)
        XCTAssertEqual(stroke.first, BlockPosition.zero)
        stroke.limit = nil
        try stroke.append(.init(x: 1, y: 1, z: 1))
        XCTAssertEqual(stroke.first, BlockPosition.zero)
        XCTAssertEqual(stroke.last, .init(x: 1, y: 1, z: 1))
        XCTAssertThrowsError(try stroke.append(.init(x: 2, y: 2, z: 2), check: { throw CancellationError() }))
        XCTAssertEqual(stroke.first, BlockPosition.zero)
        XCTAssertEqual(stroke.last, .init(x: 1, y: 1, z: 1))
    }

    func testAllFootprintsAndInterpolatedStrokesMatchFullStamping() throws {
        let path = [BlockPosition(x: -17, y: 0, z: -1), .init(x: -14, y: 2, z: 2), .init(x: -20, y: -2, z: 1), .init(x: -18, y: 0, z: -3)]
        for shape in BrushShape.allCases {
            for axis in BlockAxis.allCases {
                for width in [1, 2, 3, 4, 9, 16, 32, 33] {
                    let settings = BrushSettings(width: width, shape: shape, axis: axis, height: 2)
                    let expectedOffsets = offsets(settings)
                    XCTAssertEqual(Set(settings.offsets), Set(expectedOffsets))
                    let height = WorldHeight(minimum: -3, height: 7)
                    let limit = BlockSelection(.init(x: -32, y: -2, z: -16), .init(x: -1, y: 2, z: 15))
                    var stroke = BrushStroke(settings: settings, height: height)
                    var expected = Set<BlockPosition>()
                    var last: BlockPosition?
                    stroke.limit = limit
                    for point in path {
                        stamp(from: last, to: point, offsets: expectedOffsets, height: height, limit: limit, into: &expected)
                        let previous = stroke.cells
                        let additions = try stroke.append(point)
                        XCTAssertEqual(additions, expected.subtracting(previous))
                        XCTAssertEqual(stroke.cells, expected, "\(shape) \(axis) width \(width) at \(point)")
                        XCTAssertEqual(stroke.last, point)
                        XCTAssertEqual(stroke.bounds, bounds(expected))
                        last = point
                    }
                }
            }
        }
    }

    func testHeightClampingAndChangedLimitsDoNotSkipNewlyAvailableCells() throws {
        for heightValue in [-3, 1, 2, 33, 40] {
            for shape in BrushShape.allCases {
                for axis in BlockAxis.allCases {
                    let settings = BrushSettings(radius: 2, shape: shape, axis: axis, height: heightValue)
                    XCTAssertEqual(Set(settings.offsets), Set(offsets(settings)))
                }
            }
        }
        let settings = BrushSettings(radius: 3, shape: .sphere)
        let height = WorldHeight.overworld
        var stroke = BrushStroke(settings: settings)
        var expected = Set<BlockPosition>()
        let start = BlockPosition(x: 0, y: -64, z: 0)
        let next = BlockPosition(x: 1, y: -64, z: 0)
        stroke.limit = BlockSelection(start, start)
        try stroke.append(start)
        stamp(from: nil, to: start, offsets: offsets(settings), height: height, limit: stroke.limit, into: &expected)
        let saved = stroke.cells
        stroke.limit = nil
        try stroke.append(next)
        stamp(from: start, to: next, offsets: offsets(settings), height: height, limit: nil, into: &expected)
        XCTAssertEqual(stroke.cells, expected)
        XCTAssertEqual(saved, [start])
        XCTAssertFalse(saved.contains(next))
        XCTAssertEqual(stroke.bounds, bounds(expected))
    }

    func testCancellationAndRejectedMovementPreserveTheEntirePreviousStroke() throws {
        var stroke = BrushStroke(settings: BrushSettings(radius: 4, shape: .sphere))
        try stroke.append(.zero)
        let cells = stroke.cells
        let last = stroke.last
        let bounds = stroke.bounds
        let checks = Mutex(0)
        XCTAssertThrowsError(
            try stroke.append(
                .init(x: 8, y: 0, z: 4),
                check: {
                    let count = checks.withLock {
                        $0 += 1
                        return $0
                    }
                    if count == 7 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(stroke.cells, cells)
        XCTAssertEqual(stroke.last, last)
        XCTAssertEqual(stroke.bounds, bounds)
        XCTAssertThrowsError(try stroke.append(.init(x: 513, y: 0, z: 0)))
        XCTAssertEqual(stroke.cells, cells)
        XCTAssertEqual(stroke.last, last)
        XCTAssertEqual(stroke.bounds, bounds)
        var large = BrushStroke(settings: BrushSettings(radius: 16, shape: .box))
        try large.append(.zero)
        let original = large.cells
        XCTAssertThrowsError(try large.append(.init(x: 512, y: 0, z: 0)))
        XCTAssertEqual(large.cells, original)
        XCTAssertEqual(large.last, BlockPosition.zero)
        for radius in [-1, 17] {
            var invalid = BrushStroke(settings: BrushSettings(radius: radius, shape: .sphere))
            XCTAssertThrowsError(try invalid.append(.zero))
            XCTAssertTrue(invalid.cells.isEmpty)
            XCTAssertNil(invalid.last)
            XCTAssertNil(invalid.bounds)
        }
        for width in [Int.min, 0, 34, Int.max] {
            var invalid = BrushStroke(settings: BrushSettings(width: width, shape: .sphere))
            XCTAssertThrowsError(try invalid.append(.zero))
            XCTAssertTrue(invalid.cells.isEmpty)
        }
    }

    func testLargeStraightStrokeContainsTheEntireExpectedVolume() throws {
        let start = BlockPosition(x: -17, y: 32, z: -33)
        let end = BlockPosition(x: 239, y: 32, z: -33)
        var stroke = BrushStroke(settings: BrushSettings(radius: 16, shape: .box))
        try stroke.append(start)
        try stroke.append(end)
        let expected = BlockSelection(.init(x: -33, y: 16, z: -49), .init(x: 255, y: 48, z: -17))
        XCTAssertEqual(stroke.last, end)
        XCTAssertEqual(stroke.bounds, expected)
        XCTAssertEqual(stroke.cells.count, 314_721)
        XCTAssertTrue(stroke.cells.allSatisfy(expected.contains))
    }

    func testLongInterpolationAfterExpandingTheLimitMatchesFullStamping() throws {
        let start = BlockPosition(x: -8, y: -2, z: -8)
        let end = BlockPosition(x: 8, y: 2, z: 8)
        let height = WorldHeight(minimum: -3, height: 7)
        for shape in BrushShape.allCases {
            for axis in BlockAxis.allCases {
                let settings = BrushSettings(radius: 8, shape: shape, axis: axis, height: 5)
                var stroke = BrushStroke(settings: settings, height: height)
                var expected = Set<BlockPosition>()
                stroke.limit = BlockSelection(start, start)
                try stroke.append(start)
                stamp(from: nil, to: start, offsets: offsets(settings), height: height, limit: stroke.limit, into: &expected)
                stroke.limit = nil
                try stroke.append(end)
                stamp(from: start, to: end, offsets: offsets(settings), height: height, limit: nil, into: &expected)
                XCTAssertEqual(stroke.cells, expected, "\(shape) \(axis)")
                XCTAssertEqual(stroke.bounds, bounds(expected))
                XCTAssertEqual(stroke.last, end)
            }
        }
    }

    private func offsets(_ settings: BrushSettings) -> [SIMD3<Int>] {
        let width = min(33, max(1, settings.width))
        let height = settings.shape == .cylinder ? min(33, max(1, settings.height)) : 1
        let axis = settings.axis.index
        let aIndex = (settings.axis.index + 1) % 3
        let bIndex = (settings.axis.index + 2) % 3
        let low = BlockPosition(x: -(width / 2), y: -(width / 2), z: -(width / 2))
        let cube = BlockSelection(low, low + SIMD3(repeating: width - 1))
        let floor = BlockPosition(x: -(width / 2), y: -(height / 2), z: -(width / 2))
        let column = BlockSelection(floor, floor + SIMD3(width - 1, height - 1, width - 1))
        var result: [SIMD3<Int>] = []
        for y in -16...16 {
            for z in -16...16 {
                for x in -16...16 {
                    let p = SIMD3(x, y, z)
                    let included: Bool
                    switch settings.shape {
                    case .sphere: included = SelectionShape.ellipsoid.contains(.init(x: x, y: y, z: z), in: cube)
                    case .box: included = cube.contains(.init(x: x, y: y, z: z))
                    case .cylinder, .disk, .square:
                        let mapped = BlockPosition(x: p[aIndex], y: p[axis], z: p[bIndex])
                        included = (settings.shape == .square ? SelectionShape.box : .cylinder).contains(mapped, in: column)
                    }
                    if included { result.append(p) }
                }
            }
        }
        return result
    }

    private func stamp(
        from last: BlockPosition?, to point: BlockPosition, offsets: [SIMD3<Int>], height: WorldHeight,
        limit: BlockSelection?, into cells: inout Set<BlockPosition>
    ) {
        let start = last ?? point
        let delta = point.vector - start.vector
        let count = max(1, Int(abs(delta.x)), Int(abs(delta.y)), Int(abs(delta.z)))
        for step in 0...count {
            let center =
                start.vector
                + SIMD3(
                    (delta.x * Double(step) / Double(count)).rounded(),
                    (delta.y * Double(step) / Double(count)).rounded(), (delta.z * Double(step) / Double(count)).rounded())
            for offset in offsets {
                let p = BlockPosition(x: Int(center.x) + offset.x, y: Int(center.y) + offset.y, z: Int(center.z) + offset.z)
                if p.y >= height.minimum, p.y < height.maximum, limit?.contains(p) ?? true { cells.insert(p) }
            }
        }
    }

    private func bounds(_ cells: Set<BlockPosition>) -> BlockSelection? {
        guard let first = cells.first else { return nil }
        var low = first
        var high = first
        for p in cells {
            low = .init(x: min(low.x, p.x), y: min(low.y, p.y), z: min(low.z, p.z))
            high = .init(x: max(high.x, p.x), y: max(high.y, p.y), z: max(high.z, p.z))
        }
        return BlockSelection(low, high)
    }
}
