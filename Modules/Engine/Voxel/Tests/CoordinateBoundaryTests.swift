import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class CoordinateBoundaryTests: XCTestCase {
    func testNegativeBlocksAndInclusiveChunkCornersUseFloorDivision() throws {
        for x in [-33, -32, -17, -16, -1, 0, 15, 16] {
            let point = BlockPosition(x: x, y: -1, z: x)
            XCTAssertEqual(point.column.x, Int(floor(Double(x) / 16)))
            XCTAssertEqual(point.section, -1)
            XCTAssertEqual(point.index, (x & 15) + (x & 15) * 16 + 15 * 256)
            let single = BlockSelection(point, point)
            XCTAssertEqual(single.volume, 1)
            XCTAssertEqual(single.columnCount, 1)
        }
        let boundary = BlockSelection(BlockPosition(x: -16, y: -64, z: -16), BlockPosition(x: 0, y: -64, z: 0))
        XCTAssertEqual(boundary.dimensions, SIMD3(17, 1, 17))
        XCTAssertEqual(Set(boundary.columns), Set([ColumnAddress(x: -1, z: -1), .init(x: 0, z: -1), .init(x: -1, z: 0), .init(x: 0, z: 0)]))
        XCTAssertEqual(boundary.columnCount, 4)
    }

    func testCoordinateRefusalsAndOverflowingBoundsAreSafe() throws {
        for y in [-2048, 2047] { try BlockSelection(.init(x: -30_000_000, y: y, z: 30_000_000), .init(x: -30_000_000, y: y, z: 30_000_000)).validateRange() }
        for point in [BlockPosition(x: 30_000_001, y: 0, z: 0), .init(x: 0, y: 2048, z: 0), .init(x: 0, y: -2049, z: 0)] {
            XCTAssertThrowsError(try BlockSelection(point, point).validateRange()) { XCTAssertTrue($0.localizedDescription.contains("X/Z")) }
        }
        XCTAssertEqual(try BlockPosition.containing(SIMD3(-0.01, -0.01, -16.01)), BlockPosition(x: -1, y: -1, z: -17))
        XCTAssertThrowsError(try BlockPosition.containing(SIMD3(.nan, 0, 0)))
        let huge = BlockSelection(.init(x: Int.min, y: 0, z: 0), .init(x: Int.max, y: 0, z: 0))
        XCTAssertEqual(huge.dimensions.x, Int.max)
        XCTAssertEqual(huge.volume, Int.max)
        XCTAssertThrowsError(try huge.validateDocument())
    }

    func testDocumentAndEditingSelectionBudgetsRemainIndependent() throws {
        let selection = BlockSelection(.zero, .init(x: 1024, y: 0, z: 0))
        try selection.validateDocument()
        XCTAssertThrowsError(try selection.validateEdit()) { XCTAssertTrue($0.localizedDescription.contains("editing selection")) }
        let tooWide = BlockSelection(.zero, .init(x: 65_536, y: 0, z: 0))
        XCTAssertThrowsError(try tooWide.validateDocument()) { XCTAssertTrue($0.localizedDescription.contains("document")) }
    }

    func testSidePointQueryScansDepthWithoutChangingClickedHeight() throws {
        let point = BlockPosition(x: -1, y: 64, z: -1)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let column = try XCTUnwrap(ClipboardColumns.build(value, at: point)[point.column])
        for projection: OrthographicProjection in [.north, .south, .east, .west] {
            let query = MapPointQuery(point: point, projection: projection, mode: .projection, plane: 0, height: .overworld)
            XCTAssertEqual(query.geometry.width, 1)
            XCTAssertEqual(query.geometry.height, 1)
            XCTAssertEqual(query.geometry.depth, 16)
            XCTAssertEqual(try query.resolve(column), point, "\(projection)")
        }
    }
}
