import Assets
import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapCoverageTests: XCTestCase {
    func testLocalSurfaceKeepsUnknownUpdatesAndOnlyClearsKnownEmptyColumns() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let map = MapOverview(store: WorldStore(world: world), materials: MaterialLibrary(textures: [], layers: [:]))
        let a = ColumnAddress(x: 0, z: 0)
        let b = ColumnAddress(x: 1, z: 0)
        let occupied = MapOverviewColumn(
            address: a, sections: [:], surface: Array(repeating: 0xff55_aa55, count: 256), heights: Array(repeating: 15, count: 256))
        let neighbor = MapOverviewColumn(
            address: b, sections: [:], surface: Array(repeating: 0xffaa_5555, count: 256), heights: Array(repeating: 7, count: 256))
        await map.record(occupied)
        await map.record(neighbor)
        let geometry = MapGeometry(bounds: BlockSelection(BlockPosition.zero, BlockPosition(x: 47, y: 15, z: 15)), projection: .top, mode: .surface, plane: 0)
        let initialValue = await map.project(geometry, view: DocumentView(), revision: 1)
        let initial = try XCTUnwrap(initialValue)
        await map.record(MapOverviewColumn(address: a, sections: [:]))
        let unresolvedValue = await map.project(geometry, view: DocumentView(), revision: 2)
        let unresolved = try XCTUnwrap(unresolvedValue)
        XCTAssertEqual(unresolved.pixels, initial.pixels)
        XCTAssertEqual(unresolved.depths, initial.depths)
        await map.record(
            MapOverviewColumn(address: a, sections: [:], surface: Array(repeating: 0, count: 256), heights: Array(repeating: Int32.min, count: 256)))
        let clearedValue = await map.project(geometry, view: DocumentView(), revision: 3)
        let cleared = try XCTUnwrap(clearedValue)
        for y in 0..<16 {
            for x in 0..<48 {
                let index = x + y * 48
                if x < 16 {
                    XCTAssertEqual(cleared.pixels[index * 4 + 3], 0)
                    XCTAssertEqual(cleared.known?[index], 255)
                    XCTAssertEqual(cleared.depths?[index], -1)
                } else if x < 32 {
                    XCTAssertEqual(cleared.pixels[index * 4..<index * 4 + 4], initial.pixels[index * 4..<index * 4 + 4])
                    XCTAssertEqual(cleared.depths?[index], initial.depths?[index])
                } else {
                    XCTAssertEqual(cleared.known?[index], 0)
                }
            }
        }
        await map.stop()
    }

    func testSurfaceDropsTilesOutsideTheCurrentLocalRadiusWithoutReadingWorldData() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let map = MapOverview(store: store, materials: MaterialLibrary(textures: [], layers: [:]))
        let address = ColumnAddress(x: TerrainRange.chunks + 3, z: 0)
        let tile = MapOverviewColumn(
            address: address, sections: [:], surface: Array(repeating: 0xff55_aa55, count: 256), heights: Array(repeating: 15, count: 256))
        let geometry = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: address.x * 16, y: 0, z: 0), BlockPosition(x: address.x * 16 + 15, y: 15, z: 15)), projection: .top,
            mode: .surface, plane: 0)
        await map.record(tile)
        let outside = await map.project(geometry, view: DocumentView(), revision: 1)
        XCTAssertEqual(outside?.total, 0)
        await map.setLocalCenter(address)
        await map.record(tile)
        let inside = await map.project(geometry, view: DocumentView(), revision: 2)
        XCTAssertEqual(inside?.total, 1)
        await map.setLocalCenter(ColumnAddress(x: 0, z: 0))
        let retired = await map.project(geometry, view: DocumentView(), revision: 3)
        XCTAssertEqual(retired?.total, 0)
        let statistics = await store.statistics()
        XCTAssertEqual(statistics.reads, 0)
        await map.stop()
    }

    func testOverviewSummaryCannotDropASingleOccupiedVoxelInAnyCell() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let materials = MaterialLibrary(textures: [], layers: [:])
        for offset in 0..<64 {
            var indices = [UInt16](repeating: 0, count: 4096)
            for y in 0..<4 {
                for z in 0..<4 {
                    for x in 0..<4 {
                        let dx = offset & 3
                        let dz = offset >> 2 & 3
                        let dy = offset >> 4
                        indices[x * 4 + dx + (z * 4 + dz) * 16 + (y * 4 + dy) * 256] = 1
                    }
                }
            }
            let page = SectionPage(y: -1, palette: [BlockState.air, stone], indices: indices)
            let column = ChunkColumn(address: ColumnAddress(x: -2, z: -3), dataVersion: 3955, sections: [-1: page], sourceBytes: 0, fingerprint: 0)
            var colors: [BlockState: UInt32] = [:]
            let summary = try MapOverviewColumn.build(column, materials: materials, colors: &colors)
            XCTAssertTrue(summary.sections[-1]!.allSatisfy { $0 != 0 }, "Offset \(offset)")
        }
    }

}
