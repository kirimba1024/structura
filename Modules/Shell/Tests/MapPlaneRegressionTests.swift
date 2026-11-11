import Assets
import Document
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapPlaneRegressionTests: XCTestCase {
    func testPlaneMovesEveryBandAndCacheKeepsDepthForAllFourSides() throws {
        let materials = MaterialLibrary(textures: [], layers: [:])
        let cache = MapRasterCache()
        let tiles = MapTileCache()
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            let bounds = BlockSelection(.init(x: -16, y: 0, z: -16), .init(x: 31, y: 15, z: 31))
            let first = MapGeometry(bounds: bounds, projection: direction, mode: .projection, plane: 0, startsAtPlane: true)
            let next = MapGeometry(bounds: bounds, projection: direction, mode: .projection, plane: direction.reverseDepth ? -1 : 1, startsAtPlane: true)
            let xs = [2, first.width - 3]
            let row = 11
            var cells: [BlockPosition: BlockState] = [:]
            for x in xs {
                cells[first.position(x: x, y: row, depth: 0)] = BlockState(name: "minecraft:stone", properties: [:])
                cells[first.position(x: x, y: row, depth: first.planeDepth)] = BlockState(name: "minecraft:redstone_lamp", properties: ["lit": "true"])
                cells[next.position(x: x, y: row, depth: next.planeDepth)] = BlockState(name: "minecraft:dirt", properties: [:])
            }
            let columns = Self.columns(first.bounds.columns, cells: cells)
            let a = try cache.build(first, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
            let b = try cache.build(next, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
            for x in xs {
                XCTAssertEqual(a.raster.depths[x + row * first.width], Int32(first.planeDepth), direction.rawValue)
                XCTAssertEqual(b.raster.depths[x + row * first.width], Int32(next.planeDepth), direction.rawValue)
                XCTAssertEqual(b.raster.known?[x + row * first.width], 255)
            }
            let full = MapGeometry(bounds: bounds, projection: direction, mode: .projection, plane: 0)
            let silhouette = try cache.build(full, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
            XCTAssertEqual(silhouette.raster.depths[xs[0] + row * full.width], 0)
            let before = cache.statistics.builds
            let repeated = try cache.build(first, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
            XCTAssertEqual(repeated.raster.depths, a.raster.depths)
            XCTAssertEqual(cache.statistics.builds, before)
        }
    }

    @MainActor func testNumericPlaneDoesNotShiftTheVolumeAndTracksNegativeCoordinatesExactly() {
        let position = SIMD3<Double>(-770.2, 114.3, 511.4)
        let first = LocalMapGeometry.plane(at: position, height: .overworld, projection: .north, projects: true)
        let next = LocalMapGeometry.plane(at: position, height: .overworld, projection: .north, projects: true, plane: 512)
        XCTAssertEqual(first.plane, 511)
        XCTAssertEqual(first.bounds, next.bounds)
        XCTAssertEqual(first.depthRange(isCave: false).lowerBound + 1, next.depthRange(isCave: false).lowerBound)
        XCTAssertTrue(first.startsAtPlane)
        let negative = LocalMapGeometry.plane(at: SIMD3(-897.8, 19.7, 636), height: .overworld, projection: .east, projects: true)
        XCTAssertEqual(negative.plane, -898)
    }

    func testUnknownBandsAreReusedAcrossPlaneStepsAndOutOfVolumePlaneStaysUnknown() throws {
        let cache = MapRasterCache()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let tiles = MapTileCache()
        let bounds = BlockSelection(.init(x: -16, y: 0, z: -16), .init(x: 31, y: 15, z: 31))
        let first = MapGeometry(bounds: bounds, projection: .north, mode: .projection, plane: 0, startsAtPlane: true)
        let next = MapGeometry(bounds: bounds, projection: .north, mode: .projection, plane: 1, startsAtPlane: true)
        _ = try cache.build(first, columns: [:], view: DocumentView(), materials: materials, tiles: tiles, check: {})
        let builds = cache.statistics.builds
        let second = try cache.build(next, columns: [:], view: DocumentView(), materials: materials, tiles: tiles, check: {})
        XCTAssertEqual(cache.statistics.builds, builds)
        XCTAssertTrue(second.raster.known?.allSatisfy { $0 == 0 } == true)
        let outside = MapGeometry(bounds: bounds, projection: .north, mode: .projection, plane: -17, startsAtPlane: true)
        XCTAssertTrue(outside.columns.isEmpty)
        let unknown = try MapProjectionRaster.build(outside, columns: [:], materials: materials)
        XCTAssertTrue(unknown.known?.allSatisfy { $0 == 0 } == true)
        XCTAssertTrue(unknown.depths.allSatisfy { $0 == -1 })
    }

    func testProjectionMarkersExcludeCreaturesBehindTheStartPlane() async throws {
        let bounds = BlockSelection(.init(x: -16, y: 0, z: -16), .init(x: 31, y: 15, z: 31))
        let geometry = MapGeometry(bounds: bounds, projection: .north, mode: .projection, plane: 0, startsAtPlane: true)
        let entities = try WorldEntity.read(
            .list(
                type: 10,
                [-1, 1].map { z in
                    .compound(["id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(1.5), .double(4), .double(Double(z))])])
                }))
        let map = WorldMap(store: WorldStore(world: FileManager.default.temporaryDirectory), materials: MaterialLibrary(textures: [], layers: [:])) { _ in }
        let result = await map.markers(entities, geometry: geometry)
        XCTAssertEqual(result.0.count, 1)
        XCTAssertEqual(result.0.first?.position.z, 1)
        await map.finish()
    }

    private static func columns(_ addresses: [ColumnAddress], cells: [BlockPosition: BlockState]) -> [ColumnAddress: ChunkColumn] {
        var result: [ColumnAddress: ChunkColumn] = [:]
        for (i, address) in addresses.enumerated() {
            var palette = [BlockState.air]
            var indices = [UInt16](repeating: 0, count: 4096)
            for (p, state) in cells where p.column == address {
                if !palette.contains(state) { palette.append(state) }
                indices[p.index] = UInt16(palette.firstIndex(of: state)!)
            }
            result[address] = ChunkColumn(
                address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: palette, indices: indices)], sourceBytes: 0,
                fingerprint: UInt32(i + 1))
        }
        return result
    }
}
