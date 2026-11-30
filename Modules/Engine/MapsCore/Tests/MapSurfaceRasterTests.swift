import Assets
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class MapSurfaceRasterTests: XCTestCase {
    func testVerticalProjectionRendersAndPicksFromItsSelectedPlane() throws {
        let materials = MaterialLibrary(textures: [], layers: [:])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let address = ColumnAddress(x: 0, z: 0)
        func layer(section: Int, localY: Int) -> SectionPage {
            var indices = [UInt16](repeating: 0, count: 4096)
            for index in (localY * 256)..<((localY + 1) * 256) { indices[index] = 1 }
            return SectionPage(y: section, palette: [.air, stone], indices: indices)
        }
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: layer(section: 0, localY: 8), 1: layer(section: 1, localY: 0)],
            sourceBytes: 0, fingerprint: 0)
        let height = WorldHeight(minimum: 0, height: 32)
        let point = BlockPosition(x: 8, y: 12, z: 8)
        let cases: [(OrthographicProjection, Int, Int)] = [(.top, 12, 8), (.bottom, 12, 16), (.top, 20, 16), (.bottom, 4, 8)]
        for (direction, plane, y) in cases {
            let geometry = MapGeometry.viewport(
                center: .init(8, Double(plane), 8), radius: 0, projection: direction, mode: .projection,
                plane: plane, worldHeight: height, documentBounds: nil)
            XCTAssertTrue(geometry.startsAtPlane)
            let raster = try MapProjectionRaster.build(geometry, columns: [address: column], materials: materials)
            let frame = MapFrame(
                origin: address, width: geometry.width, pixels: raster.pixels, loaded: 1, total: 1,
                geometry: geometry, depths: raster.depths, known: raster.known)
            let location = frame.coordinates(point)
            let expected = BlockPosition(x: point.x, y: y, z: point.z)
            XCTAssertTrue(frame.containsTerrain(x: location.x, z: location.y))
            XCTAssertEqual(frame.exactPosition(x: location.x, z: location.y), expected)
            let query = MapPointQuery(point: point, projection: direction, mode: .projection, plane: plane, height: height)
            XCTAssertEqual(try query.resolve(column), expected)
        }
    }

    func testAllDirectionsAndModesMatchExactVoxelTracingAcrossSectionGaps() throws {
        let materials = MaterialLibrary(textures: [], layers: [:])
        let palette = [BlockState.air, BlockState(name: "minecraft:stone", properties: [:]), BlockState.omitted]
        let address = ColumnAddress(x: -1, z: -1)
        let sections = Dictionary(
            uniqueKeysWithValues: [-2, 0, 1].map { sy in
                (
                    sy,
                    SectionPage(
                        y: sy, palette: palette,
                        indices: (0..<4096).map { i in
                            UInt16((i * 7 + i / 19 + sy * sy) % 13 < 6 ? 0 : i % 17 == 0 ? 2 : 1)
                        })
                )
            })
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
        let bounds = BlockSelection(BlockPosition(x: -16, y: -25, z: -16), BlockPosition(x: -1, y: 27, z: -1))
        for direction in OrthographicProjection.allCases {
            for mode in MapMode.allCases {
                for plane in [-40, -18, -12, -8, -1, 2, 18, 40] {
                    for step in [1, 2, 4] {
                        let geometry = MapGeometry(
                            bounds: bounds, projection: direction, mode: mode, plane: plane, step: step)
                        let result = try MapProjectionRaster.build(
                            geometry, columns: [address: column], materials: materials)
                        for y in 0..<geometry.height {
                            for x in 0..<geometry.width {
                                func state(_ depth: Int) -> BlockState {
                                    let p = geometry.position(x: x, y: y, depth: depth)
                                    return sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15) ?? BlockState.air
                                }
                                let axis = direction.depthAxis
                                let low = [bounds.lower.x, bounds.lower.y, bounds.lower.z][axis]
                                let high = [bounds.upper.x, bounds.upper.y, bounds.upper.z][axis]
                                let planeDepth = direction.reverseDepth ? high - plane : plane - low
                                let cave =
                                    mode == .cave
                                    || mode == .auto
                                        && (0..<geometry.depth).contains {
                                            $0 < planeDepth && !state($0).isAir && !state($0).isOmitted
                                        }
                                let start = mode == .slice || mode == .cutaway || cave ? min(geometry.depth, max(0, planeDepth)) : 0
                                let end = mode == .slice ? min(geometry.depth, max(0, planeDepth + 1)) : geometry.depth
                                var foundAir = !cave
                                var expected = -1
                                for depth in start..<max(start, end) {
                                    let block = state(depth)
                                    if block.isOmitted { continue }
                                    if block.isAir {
                                        foundAir = true
                                        continue
                                    }
                                    if foundAir {
                                        expected = depth
                                        break
                                    }
                                }
                                let pixel = x + y * geometry.width
                                XCTAssertEqual(
                                    result.depths[pixel], Int32(expected),
                                    "\(direction), \(mode), plane \(plane), step \(step)")
                                XCTAssertEqual(result.pixels[pixel * 4 + 3], expected < 0 ? 0 : 255)
                            }
                        }
                    }
                }
            }
        }
    }
}
