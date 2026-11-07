import Maps
import MapsCore
import Meshing
import XCTest

@testable import Shell

@MainActor final class MapZoomTests: XCTestCase {
    private let size = CGSize(width: 320, height: 200)
    private let camera = SIMD3<Double>(-166, 128, 148)

    func testEveryMiniMapZoomInputShowsTheStoredSpanWithinOneLimit() throws {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: true)
        let wheel = try XCTUnwrap(MapInteraction.scroll(SIMD2(0, -40), precise: false, zoom: false))
        let trackpad = try XCTUnwrap(MapInteraction.scroll(SIMD2(0, -300), precise: true, zoom: true))
        for projection in [MapProjection.top, .north, .east] {
            for step in 0..<12 {
                switch step % 4 {
                case 0: maps.zoomCrossSection(projection, factor: 0.5, region: maps.miniRegion(at: camera, projection: projection, size: size))
                case 1: maps.scroll(wheel, size: size, projection: projection, anchor: SIMD2(0.3, 0.6))
                case 2: maps.scroll(trackpad, size: size, projection: projection, anchor: SIMD2(0.7, 0.2))
                default:
                    let anchor = SIMD2(0.4, 0.5)
                    for magnification in [0.9, 0.5, 0.01] {
                        let preview = maps.zoomedMiniRegion(at: camera, projection: projection, size: size, by: magnification, at: anchor, frame: nil)
                        XCTAssertLessThanOrEqual(preview.span, LocalMapGeometry.span)
                    }
                    let preview = maps.zoomedMiniRegion(at: camera, projection: projection, size: size, by: 0.01, at: anchor, frame: nil)
                    maps.scroll(.zoom(0.01), size: size, projection: projection, anchor: anchor)
                    let released = maps.miniRegion(at: camera, projection: projection, size: size)
                    XCTAssertEqual(released.span, preview.span)
                    XCTAssertEqual(released.center, preview.center)
                }
                let shown = maps.miniRegion(at: camera, projection: projection, size: size).span
                XCTAssertEqual(shown, maps.miniSpan(projection))
                XCTAssertTrue((16...LocalMapGeometry.span).contains(shown), "\(projection) \(step): \(shown)")
            }
        }
    }

    func testOneZoomInAtTheOutwardLimitChangesTheViewAtOnce() {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: true)
        for _ in 0..<12 { maps.zoomCrossSection(.north, factor: 0.5, region: maps.miniRegion(at: camera, projection: .north, size: size)) }
        XCTAssertEqual(maps.miniRegion(at: camera, projection: .north, size: size).span, LocalMapGeometry.span)
        XCTAssertFalse(maps.canZoomCrossSection(.north, factor: 0.5))
        maps.zoomCrossSection(.north, factor: 2, region: maps.miniRegion(at: camera, projection: .north, size: size))
        XCTAssertEqual(maps.miniRegion(at: camera, projection: .north, size: size).span, LocalMapGeometry.span / 2)
        XCTAssertTrue(maps.canZoomCrossSection(.north, factor: 0.5))
        for _ in 0..<12 { maps.zoomCrossSection(.north, factor: 2, region: maps.miniRegion(at: camera, projection: .north, size: size)) }
        XCTAssertEqual(maps.miniRegion(at: camera, projection: .north, size: size).span, 16)
        XCTAssertFalse(maps.canZoomCrossSection(.north, factor: 2))
    }

    func testCameraMotionAndLoadedCoverageDoNotChangeTheChosenZoom() {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: true)
        maps.scroll(.zoom(0.3), size: size, projection: .north, anchor: SIMD2(0.8, 0.4))
        let chosen = maps.miniRegion(at: camera, projection: .north, size: size).span
        for offset in [1.0, 16, 200] {
            let position = camera + SIMD3(offset, 0, offset)
            maps.update(position: position, sideVisible: true)
            XCTAssertEqual(maps.miniRegion(at: position, projection: .north, size: size).span, chosen, "\(offset)")
            let geometry = LocalMapGeometry.plane(at: position, height: .overworld, projection: .north)
            for coverage in [[MapPixelRect(x: 500, y: 100, width: 24, height: 24)], [MapPixelRect(x: 0, y: 0, width: 1024, height: 384)]] {
                let frame = MapFrame(origin: .init(x: 0, z: 0), width: 1024, pixels: Data(), loaded: 1, total: 1, geometry: geometry, coverage: coverage)
                XCTAssertEqual(maps.miniRegion(at: position, projection: .north, size: size, frame: frame).span, chosen)
            }
        }
    }

    func testMapWorkspacePinchReleaseKeepsThePreviewAndTheLoupeStopsAtTheLimit() {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: false)
        maps.shown = true
        let size = CGSize(width: 640, height: 400)
        let anchor = SIMD2(0.25, 0.75)
        let preview = maps.zoomedRegion(.top, size: size, by: 0.001, at: anchor).region
        maps.scroll(.zoom(0.001), size: size, projection: .top, anchor: anchor)
        let released = maps.region(.top, size: size)
        XCTAssertEqual(released.span, preview.span, accuracy: 1e-9)
        XCTAssertEqual(released.center, preview.center)
        XCTAssertEqual(maps.region(.top).span, LocalMapGeometry.span, accuracy: 1e-9)
        XCTAssertFalse(maps.canZoom(0.5))
        maps.zoom(2)
        XCTAssertEqual(maps.region(.top).span, LocalMapGeometry.span / 2, accuracy: 1e-9)
        XCTAssertTrue(maps.canZoom(0.5))
    }

    func testTrackpadMomentumNeverZoomsButStillPans() {
        XCTAssertNil(MapInteraction.scroll(SIMD2(0, 20), precise: true, zoom: true, momentum: true))
        guard case .pan? = MapInteraction.scroll(SIMD2(5, 3), precise: true, zoom: false, momentum: true) else {
            return XCTFail("Momentum no longer pans the map")
        }
    }
}
