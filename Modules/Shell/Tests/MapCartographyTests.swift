import Assets
import Document
import Maps
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapCartographyTests: XCTestCase {
    func testPerpendicularPlanesFollowTheirOwnAxisAndResumeAfterHiding() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        for plane in maps.crossSections { plane.projects = false }
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.update(position: SIMD3(3, 60, 5), sideVisible: true)
        await maps.waitUntilIdle()
        let first = try maps.crossSections.map { try XCTUnwrap($0.frame) }
        XCTAssertEqual(first.map { $0.geometry?.plane }, [5, 3])
        XCTAssertEqual(first.map { $0.geometry?.projection }, [.north, .east])
        XCTAssertTrue(first.allSatisfy { $0.pixels.contains { $0 != 0 } })
        maps.update(position: SIMD3(3, 400, 5), sideVisible: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.crossSections.map { $0.frame?.revision }, first.map(\.revision))
        maps.update(position: SIMD3(4, 400, 5), sideVisible: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.crossSections[0].frame?.revision, first[0].revision)
        XCTAssertGreaterThan(try XCTUnwrap(maps.crossSections[1].frame?.revision), first[1].revision)
        maps.update(position: SIMD3(4, 400, 5), sideVisible: false)
        maps.update(position: SIMD3(-0.1, 400, -0.1), sideVisible: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.crossSections.map { $0.frame?.geometry?.plane }, [-1, -1])
        XCTAssertTrue(maps.crossSections.allSatisfy { !$0.updating })
        await maps.retire().value
        XCTAssertTrue(maps.crossSections.allSatisfy { $0.frame == nil && $0.image == nil })
    }

    func testMiniAndDetailedSurfaceReuseTheSameTilesAndPublishBeforeIcons() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: MaterialLibrary(textures: [], layers: [:])) { frames.append($0) }
        await map.update(center: ColumnAddress(x: 0, z: 0), radius: 2, slice: nil, view: DocumentView(), revision: 1)
        await map.waitUntilIdle()
        let mini = try XCTUnwrap(frames.last)
        let before = await map.surfaceStatistics
        XCTAssertGreaterThan(before.builds, 0)
        frames.removeAll()
        await map.update(center: ColumnAddress(x: 0, z: 0), radius: 2, slice: nil, view: DocumentView(), revision: 2, detailed: true)
        await map.waitUntilIdle()
        let detailed = try XCTUnwrap(frames.last)
        let after = await map.surfaceStatistics
        XCTAssertEqual(before.builds, after.builds)
        XCTAssertEqual(detailed.pixels, mini.pixels)
        XCTAssertEqual(detailed.depths, mini.depths)
        XCTAssertEqual(detailed.geometry, mini.geometry)
        XCTAssertTrue(try XCTUnwrap(frames.first).icons.isEmpty)
        XCTAssertTrue(try XCTUnwrap(frames.first).entities.isEmpty)
        await map.finish()
    }

    func testFollowCameraUsesIndividualBlocksAndPinnedPlaneStaysFixed() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.shown = true
        maps.radius = 0
        maps.chooseMode(.slice)
        maps.selectProjection(.top)
        maps.update(position: SIMD3(8, 4, 8), sideVisible: false)
        await maps.waitUntilIdle()
        maps.update(position: SIMD3(8, 5, 8), sideVisible: false)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.geometry?.plane, 5)
        maps.setPlane(2)
        maps.update(position: SIMD3(8, 7, 8), sideVisible: false)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.geometry?.plane, 2)
        maps.setPlane(nil)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.geometry?.plane, 7)
        await maps.retire().value
    }

    func testRectangularMapKeepsCoordinatesAndZoomAnchor() {
        let region = MapViewRegion(center: SIMD3(4, 8, 12), span: 768, projection: .east, verticalSpan: 384)
        let unit = SIMD2(0.25, 0.7)
        let point = region.position(unit)
        XCTAssertEqual(region.coordinates(point).x, unit.x, accuracy: 1e-12)
        XCTAssertEqual(region.coordinates(point).y, unit.y, accuracy: 1e-12)
        let zoomed = region.zoomed(by: 2, at: unit)
        XCTAssertEqual(zoomed.height, 192)
        for axis in 0..<3 { XCTAssertEqual(zoomed.position(unit)[axis], point[axis], accuracy: 1e-12) }
    }
}

final class MapColoringTests: XCTestCase {
    func testCutawayKeepsSolidPlaneWhereCavesSearchForAirAndSliceHasNoFloor() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        for y in [0, 1, 8, 9, 10, 15] { indices[y * 256] = 1 }
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [BlockState.air, stone], indices: indices)], sourceBytes: 0, fingerprint: 0)
        for (mode, plane, expected) in [(MapMode.surface, 9, 15), (.cutaway, 9, 9), (.cave, 9, 1), (.slice, 7, -1), (.cutaway, 7, 1)] {
            let geometry = MapGeometry(
                bounds: BlockSelection(BlockPosition.zero, BlockPosition(x: 0, y: 15, z: 0)),
                projection: .top, mode: mode, plane: plane)
            let result = try MapProjectionRaster.build(geometry, columns: [address: column], materials: MaterialLibrary(textures: [], layers: [:]))
            XCTAssertEqual(result.depths.first, expected < 0 ? -1 : Int32(15 - expected), "\(mode) at \(plane)")
        }
    }

    func testHeightAndContoursKeepUnknownPixelsAndUseFixedWorldHeight() throws {
        let geometry = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: 0, y: -16, z: 0), BlockPosition(x: 3, y: 15, z: 0)),
            projection: .top, mode: .surface, plane: 0)
        let frame = MapFrame(
            origin: ColumnAddress(x: 0, z: 0), width: 4, pixels: Data(repeating: 255, count: 16), loaded: 1, total: 1,
            geometry: geometry, depths: [8, 7, -1, 0], known: Data([255, 255, 255, 0]))
        let height = WorldHeight(minimum: -16, height: 32)
        let colors = try MapColorStyle(coloring: .height).pixels(frame, height: height)
        let lines = try MapColorStyle(coloring: .height, contours: true).pixels(frame, height: height)
        let expected = MapColorStyle.heightColor(7, in: height)
        XCTAssertEqual(Array(colors[0..<3]), [expected.x, expected.y, expected.z])
        XCTAssertLessThan(lines[4], colors[4])
        XCTAssertEqual(colors[8..<16], frame.pixels[8..<16])
        XCTAssertEqual(try MapColorStyle().pixels(frame, height: height), frame.pixels)
        XCTAssertEqual(colors[3], 255)
    }
}
