import Voxel
import WorldModel
import XCTest

final class BrushInputValidationTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    func testInvalidCoordinatesDoNotChangeAnEmptyOrExistingStroke() throws {
        let invalid = [
            BlockPosition(x: Int.min, y: 0, z: 0), .init(x: Int.max, y: 0, z: 0),
            .init(x: 0, y: Int.min, z: 0), .init(x: 0, y: Int.max, z: 0),
            .init(x: 0, y: 0, z: Int.min), .init(x: 0, y: 0, z: Int.max),
            .init(x: 30_000_001, y: 0, z: 0), .init(x: 0, y: 2048, z: 0),
        ]
        for populated in [false, true] {
            var stroke = BrushStroke(radius: 0, round: false)
            if populated { try stroke.append(.init(x: 1, y: 0, z: 1)) }
            let cells = stroke.cells
            let last = stroke.last
            let bounds = stroke.bounds
            for point in invalid {
                XCTAssertThrowsError(try stroke.append(point))
                XCTAssertEqual(stroke.cells, cells)
                XCTAssertEqual(stroke.last, last)
                XCTAssertEqual(stroke.bounds, bounds)
            }
        }
    }

    func testExtrudeRejectsExtremeAndOutOfRangeDistancesWithoutOverflowing() throws {
        let source = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        for axis in BlockAxis.allCases {
            for distance in [Int.min, Int.max, -129, 0, 129] {
                XCTAssertThrowsError(try source.extruded(axis: axis, distance: distance))
            }
        }
        XCTAssertEqual(source.indices, [0])
        XCTAssertEqual(source.size, SIMD3(repeating: 1))
    }

    func testExtrudeRepeatsSolidCellsAndLeavesAirAndOmissionsUnspecified() throws {
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 3), palette: [stone, .air], indices: [0, 1, .max], objects: [])
        for distance in [-128, -1, 1, 128] {
            let result = try source.extruded(axis: .x, distance: distance)
            let width = abs(distance) + 1
            XCTAssertEqual(result.size, SIMD3(width, 1, 3))
            XCTAssertEqual(result.indices, [UInt32](repeating: 0, count: width) + [UInt32](repeating: .max, count: width * 2))
            XCTAssertEqual(result.palette, source.palette)
            try result.validate()
        }
    }

    func testExtrudeRejectsMalformedGeometryBeforeReadingPaletteReferences() throws {
        for indices: [UInt32] in [[], [1], [.max, 0]] {
            let source = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: indices, objects: [])
            XCTAssertThrowsError(try source.extruded(axis: .x, distance: 1))
        }
    }
}
