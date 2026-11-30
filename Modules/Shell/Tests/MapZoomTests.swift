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
        for projection in [OrthographicProjection.top, .north, .east] {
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

    func testIsometricWheelAndLoupeShareTheClosestZoomAfterASideProjection() {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: false)
        maps.shown = true
        maps.mode = .isometric
        maps.projection = .north
        for _ in 0..<12 { maps.zoom(2) }
        let closest = maps.isometricRegion(size: size)
        XCTAssertEqual(closest.span, 4)
        XCTAssertFalse(maps.canZoom(2))
        maps.scroll(.zoom(2), size: size, projection: .top, anchor: SIMD2(repeating: 0.5))
        XCTAssertEqual(maps.isometricRegion(size: size), closest)
        maps.scroll(.zoom(0.5), size: size, projection: .top, anchor: SIMD2(repeating: 0.5))
        XCTAssertEqual(maps.isometricRegion(size: size).span, 8)
        maps.zoom(2)
        XCTAssertEqual(maps.isometricRegion(size: size), closest)
    }

    func testNativePinchUpdatesTheStoredViewWithoutASeparateReleaseScale() throws {
        for delta in [0, -1, -2, Double.nan, .infinity, -.infinity] { XCTAssertNil(MapInteraction.magnify(delta)) }
        for mode in [MapMode.surface, .isometric] {
            let maps = MapSession()
            maps.update(position: camera, sideVisible: false)
            maps.shown = true
            maps.mode = mode
            maps.radius = -0.375
            let anchor = SIMD2(0.2, 0.85)
            func point() -> SIMD3<Double> {
                mode == .isometric ? maps.isometricRegion(size: size).position(anchor) : maps.region(.top, size: size).position(anchor)
            }
            let fixed = point()
            for delta in [-0.5, -0.8, -0.9, -0.9, -0.99] {
                let motion = try XCTUnwrap(MapInteraction.magnify(delta))
                maps.scroll(motion, size: size, projection: .top, anchor: anchor)
                for axis in 0..<3 { XCTAssertEqual(point()[axis], fixed[axis], accuracy: 1e-8) }
            }
            XCTAssertEqual(maps.region(.top).span, LocalMapGeometry.span)
            let center = maps.pinnedCenter
            let radius = maps.radius
            for _ in 0..<20 {
                maps.scroll(try XCTUnwrap(MapInteraction.magnify(-0.99)), size: size, projection: .top, anchor: anchor)
            }
            XCTAssertEqual(maps.radius, radius)
            XCTAssertEqual(maps.pinnedCenter, center)
            maps.scroll(try XCTUnwrap(MapInteraction.magnify(1)), size: size, projection: .top, anchor: anchor)
            XCTAssertEqual(maps.region(.top).span, LocalMapGeometry.span / 2)
            for axis in 0..<3 { XCTAssertEqual(point()[axis], fixed[axis], accuracy: 1e-8) }
        }
    }

    func testWheelAndPinchKeepTheVisibleAnchorThroughDragRelease() throws {
        let wheel = try XCTUnwrap(MapInteraction.scroll(SIMD2(0, 10), precise: false, zoom: false))
        let pinch = try XCTUnwrap(MapInteraction.magnify(1))
        let translation = CGSize(width: 100, height: -50)
        let dragOffset = SIMD2<Double>(translation.width / size.width, translation.height / size.height)
        let anchor = SIMD2(0.15, 0.85)
        let views: [(MapMode, OrthographicProjection)] = [(.surface, .top), (.slice, .north), (.projection, .west)]
        for shown in [false, true] {
            for (mode, projection) in views {
                let maps = MapSession()
                maps.update(position: camera, sideVisible: !shown)
                maps.shown = shown
                maps.mode = mode
                maps.projection = projection
                func region() -> MapViewRegion {
                    shown ? maps.region(projection, size: size) : maps.miniRegion(at: camera, projection: projection, size: size)
                }
                func visible() -> MapViewRegion {
                    let base = region()
                    return MapViewRegion(center: base.panned(dragOffset), span: base.span, projection: projection, verticalSpan: base.verticalSpan)
                }
                let point = visible().position(anchor)
                for motion in [wheel, pinch, .zoom(1e20)] {
                    let previousSpan = region().span
                    maps.scroll(motion, size: size, projection: projection, anchor: anchor, dragOffset: dragOffset)
                    XCTAssertLessThan(region().span, previousSpan)
                    for axis in 0..<3 { XCTAssertEqual(visible().position(anchor)[axis], point[axis], accuracy: 1e-8) }
                }
                let limit = region()
                let beforeRelease = visible()
                maps.scroll(pinch, size: size, projection: projection, anchor: anchor, dragOffset: dragOffset)
                XCTAssertEqual(region(), limit)
                maps.pan(translation, size: size, projection: projection)
                XCTAssertEqual(region(), beforeRelease)
            }
        }
    }

    func testRapidOutwardWheelBurstKeepsItsAnchorAndStopsWithoutMovingTheMap() throws {
        let wheel = try XCTUnwrap(MapInteraction.scroll(SIMD2(0, -120), precise: false, zoom: false))
        let anchor = SIMD2(0.93, 0.07)
        for mode in [MapMode.surface, .isometric] {
            for size in [CGSize(width: 960, height: 320), CGSize(width: 320, height: 960)] {
                let maps = MapSession()
                maps.update(position: camera + SIMD3(0.123, 0.456, 0.789), sideVisible: false)
                maps.shown = true
                maps.mode = mode
                maps.radius = -0.375
                func region() -> (span: Double, center: SIMD3<Double>, point: SIMD3<Double>) {
                    if mode == .isometric {
                        let region = maps.isometricRegion(size: size)
                        return (region.span, region.center, region.position(anchor))
                    }
                    let region = maps.region(.top, size: size)
                    return (maps.region(.top).span, region.center, region.position(anchor))
                }
                let point = region().point
                for _ in 0..<12 {
                    let previous = region().span
                    maps.scroll(wheel, size: size, projection: .top, anchor: anchor)
                    let next = region()
                    XCTAssertGreaterThanOrEqual(next.span, previous)
                    for axis in 0..<3 { XCTAssertEqual(next.point[axis], point[axis], accuracy: 1e-8) }
                }
                let limit = region()
                XCTAssertEqual(limit.span, LocalMapGeometry.span)
                XCTAssertFalse(maps.canZoom(0.5))
                for _ in 0..<32 { maps.scroll(wheel, size: size, projection: .top, anchor: anchor) }
                XCTAssertEqual(region().center, limit.center)
                XCTAssertEqual(region().span, limit.span)
                maps.zoom(2)
                XCTAssertEqual(region().span, limit.span / 2)
            }
        }
    }
}
