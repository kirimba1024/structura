import Assets
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class MapSliceRasterTests: XCTestCase {
    func testSideProjectionsMatchVoxelRaysIncludingUnknownEmptyAndReversedSections() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let materials = MaterialLibrary(textures: [], layers: [:])
        let bounds = BlockSelection(BlockPosition(x: -19, y: -17, z: -19), BlockPosition(x: 18, y: 18, z: 18))
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in bounds.columns where address != ColumnAddress(x: 0, z: 0) {
            var sections: [Int: SectionPage] = [:]
            for sy in -2...1 where sy != 1 {
                sections[sy] = SectionPage(
                    y: sy, palette: [BlockState.air, stone, .omitted],
                    indices: (0..<4096).map {
                        UInt16(($0 * 7 + sy + 2) % 11 == 0 ? 2 : $0 % 3 == 0 ? 1 : 0)
                    })
            }
            columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
        }
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            for step in [1, 2, 3] {
                let geometry = MapGeometry(bounds: bounds, projection: direction, mode: .projection, plane: 0, step: step)
                let actual = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
                for y in 0..<geometry.height {
                    for x in 0..<geometry.width {
                        let pixel = x + y * geometry.width
                        var expectedDepth: Int32 = -1
                        var known: UInt8 = 255
                        for depth in 0..<geometry.depth {
                            let point = geometry.position(x: x, y: y, depth: depth)
                            guard let column = columns[point.column] else {
                                known = 0
                                continue
                            }
                            let state = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? BlockState.air
                            if state.isOmitted {
                                known = 0
                            } else if !state.isAir {
                                expectedDepth = Int32(depth)
                                break
                            }
                        }
                        XCTAssertEqual(actual.depths[pixel], expectedDepth)
                        XCTAssertEqual(actual.known?[pixel], known)
                        XCTAssertEqual(actual.pixels[pixel * 4 + 3], expectedDepth < 0 ? 0 : 255)
                    }
                }
            }
        }
    }

    func testPointRefinementUsesThePresentedPlaneAndReadsItsColumnsInRayOrder() throws {
        let bounds = BlockSelection(.init(x: -20, y: 0, z: -20), .init(x: 19, y: 8, z: 19))
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            let frame = MapGeometry(
                bounds: bounds, projection: direction, mode: .projection,
                plane: direction.reverseDepth ? 1 : -1, step: 2, startsAtPlane: true)
            let point = BlockPosition(x: 3, y: 3, z: 3)
            let query = try XCTUnwrap(MapPointQuery(point: point, frame: frame))
            XCTAssertGreaterThan(query.segments.count, 1)
            var positions: [BlockPosition] = []
            for segment in query.segments {
                XCTAssertEqual(segment.geometry.bounds.columnCount, 1)
                XCTAssertEqual(segment.geometry.width, 1)
                XCTAssertEqual(segment.geometry.height, 1)
                for depth in segment.geometry.depthRange(isCave: false) {
                    let position = segment.geometry.position(x: 0, y: 0, depth: depth)
                    XCTAssertEqual(position.vector[direction.horizontalAxis], point.vector[direction.horizontalAxis])
                    XCTAssertEqual(position.vector[direction.verticalAxis], point.vector[direction.verticalAxis])
                    positions.append(position)
                }
            }
            let expected = frame.depthRange(isCave: false).map { frame.position(x: 0, y: 0, depth: $0).vector[direction.depthAxis] }
            XCTAssertEqual(positions.map { $0.vector[direction.depthAxis] }, expected)
        }
    }

    func testSideSlicesMatchIndividualVoxelsAcrossDirectionsAndChunkBoundaries() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let materials = MaterialLibrary(textures: [], layers: [:])
        let bounds = BlockSelection(BlockPosition(x: -19, y: -17, z: -19), BlockPosition(x: 18, y: 18, z: 18))
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in bounds.columns where address != ColumnAddress(x: 0, z: 0) {
            var sections: [Int: SectionPage] = [:]
            for sy in -2...1 {
                let indices = (0..<4096).map { UInt16(($0 * 7 + sy + 2) % 11 == 0 ? 2 : $0 % 3 == 0 ? 1 : 0) }
                sections[sy] = SectionPage(y: sy, palette: [BlockState.air, stone, .omitted], indices: indices)
            }
            columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
        }
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            let color = materials.averageColor(for: stone, face: direction.face)
            for step in [1, 2, 3] {
                for plane in [-17, -1, 0, 16] {
                    let geometry = MapGeometry(bounds: bounds, projection: direction, mode: .slice, plane: plane, step: step)
                    let actual = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
                    for y in 0..<geometry.height {
                        for x in 0..<geometry.width {
                            let point = geometry.position(x: x, y: y, depth: geometry.planeDepth)
                            let pixel = x + y * geometry.width
                            let state = columns[point.column]?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15)
                            let solid = state == stone
                            XCTAssertEqual(actual.depths[pixel], solid ? Int32(geometry.planeDepth) : -1)
                            XCTAssertEqual(actual.known?[pixel], state == nil || state?.isOmitted == true ? 0 : 255)
                            XCTAssertEqual(Array(actual.pixels[pixel * 4..<pixel * 4 + 4]), solid ? [color.x, color.y, color.z, 255] : [0, 0, 0, 0])
                        }
                    }
                }
            }
        }
    }
}
