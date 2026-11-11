import Assets
import Document
import Maps
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import XCTest

@testable import Shell

@MainActor final class MapScrollTests: XCTestCase {
    func testWheelZoomPreservesThePointerInEveryProjection() throws {
        let motion = try XCTUnwrap(MapInteraction.scroll(SIMD2(0, 3), precise: false, zoom: false))
        for projection in OrthographicProjection.allCases {
            let maps = MapSession()
            maps.shown = true
            maps.radius = 8
            maps.pinnedCenter = SIMD3(123, 70, -456)
            let anchor = SIMD2<Double>(0.17, 0.81)
            let before = maps.region(projection)
            maps.scroll(motion, size: CGSize(width: 512, height: 512), projection: projection, anchor: anchor)
            let after = maps.region(projection)
            XCTAssertLessThan(after.span, before.span)
            for axis in 0..<3 { XCTAssertEqual(after.position(anchor)[axis], before.position(anchor)[axis], accuracy: 1e-9) }
        }
    }

    func testTrackpadPanUsesBothAxesAndPreservesThePerpendicularCoordinate() throws {
        let motion = try XCTUnwrap(MapInteraction.scroll(SIMD2(25, -50), precise: true, zoom: false))
        for projection in OrthographicProjection.allCases {
            let maps = MapSession()
            maps.shown = true
            maps.radius = 8
            maps.pinnedCenter = SIMD3(100, 70, 200)
            let before = maps.region(projection)
            maps.scroll(motion, size: CGSize(width: 250, height: 250), projection: projection, anchor: SIMD2(repeating: 0.5))
            let after = maps.region(projection)
            XCTAssertEqual(after.center, before.panned(SIMD2(0.1, -0.2)))
            XCTAssertEqual(after.center[projection.depthAxis], before.center[projection.depthAxis])
            XCTAssertEqual(after.span, before.span)
        }
        guard case .zoom = MapInteraction.scroll(SIMD2(0, 50), precise: true, zoom: true) else { return XCTFail("Command-scroll must zoom") }
    }

    func testInvalidScrollAndScrollOutsideTheMapDoNotChangeIt() {
        XCTAssertNil(MapInteraction.scroll(.zero, precise: true, zoom: false))
        XCTAssertNil(MapInteraction.scroll(SIMD2(.nan, 1), precise: false, zoom: true))
        XCTAssertNil(MapInteraction.scroll(SIMD2(1, .infinity), precise: true, zoom: false))
        let maps = MapSession()
        let size = CGSize(width: 500, height: 500)
        let radius = maps.radius
        maps.scroll(.zoom(2), size: size, projection: .top, anchor: SIMD2(repeating: 0.5))
        XCTAssertEqual(maps.radius, radius)
        maps.shown = true
        for scale in [0, -1, Double.nan, .infinity] {
            maps.scroll(.zoom(scale), size: size, projection: .top, anchor: SIMD2(repeating: 0.5))
        }
        maps.scroll(.zoom(2), size: .zero, projection: .top, anchor: SIMD2(repeating: 0.5))
        maps.scroll(.zoom(2), size: size, projection: .top, anchor: SIMD2(-1, 0.5))
        XCTAssertEqual(maps.radius, radius)
        XCTAssertNil(maps.pinnedCenter)
    }

    func testEveryMiniMapSupportsPointerZoomAndDragThenFollowsFlight() throws {
        let maps = MapSession()
        let size = CGSize(width: 320, height: 200)
        let camera = SIMD3<Double>(-166, 128, 148)
        let anchor = SIMD2<Double>(0.2, 0.7)
        maps.update(position: camera, sideVisible: true)
        let motion = try XCTUnwrap(MapInteraction.scroll(SIMD2(0, 12), precise: true, zoom: true))
        for direction in [OrthographicProjection.top, .north, .east] {
            let before = maps.miniRegion(at: camera, projection: direction, size: size)
            maps.scroll(motion, size: size, projection: direction, anchor: anchor)
            let zoomed = maps.miniRegion(at: camera, projection: direction, size: size)
            XCTAssertLessThan(zoomed.span, before.span)
            for axis in 0..<3 { XCTAssertEqual(zoomed.position(anchor)[axis], before.position(anchor)[axis], accuracy: 1e-9) }
            maps.pan(CGSize(width: 64, height: 20), size: size, projection: direction)
            let dragged = maps.miniRegion(at: camera, projection: direction, size: size)
            XCTAssertEqual(dragged.center, zoomed.panned(SIMD2(0.2, 0.1)))
            maps.update(position: camera, sideVisible: true, force: true)
            XCTAssertEqual(maps.miniRegion(at: camera, projection: direction, size: size), dragged)
        }
        let spans = maps.miniSpans
        maps.update(position: camera + SIMD3(1, 0, 0), sideVisible: true)
        XCTAssertTrue(maps.miniCenters.isEmpty)
        XCTAssertEqual(maps.miniSpans, spans)
        XCTAssertEqual(maps.miniRegion(at: camera + SIMD3(1, 0, 0), projection: .top, size: size).center, camera + SIMD3(1, 0, 0))
    }

    func testScrollBurstUsesThePreparedRegionAndRetirementClearsIt() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        maps.shown = true
        maps.update(position: SIMD3(1, 2, 1), sideVisible: false, force: true)
        await maps.waitUntilIdle()
        let revision = try XCTUnwrap(maps.frame).revision
        for _ in 0..<200 { maps.scroll(.pan(SIMD2(1, 0)), size: CGSize(width: 500, height: 500), projection: .top, anchor: SIMD2(repeating: 0.5)) }
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.revision, revision)
        maps.scroll(.zoom(2), size: CGSize(width: 500, height: 500), projection: .top, anchor: SIMD2(repeating: 0.5))
        await maps.retire().value
        await maps.waitUntilIdle()
        XCTAssertNil(maps.frame)
        XCTAssertTrue(maps.contents.isEmpty)
    }
}
