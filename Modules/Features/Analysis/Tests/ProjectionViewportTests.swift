import Analysis
import XCTest

final class ProjectionViewportTests: XCTestCase {
    func testFitKeepsWideAndTallImagesInProportionWithWholePixels() {
        let viewport = ProjectionViewport()
        let wide = viewport.imageRect(image: SIMD2(80, 20), in: SIMD2(240, 180))
        XCTAssertEqual(wide.origin, SIMD2(0, 60))
        XCTAssertEqual(wide.size, SIMD2(240, 60))
        let tall = viewport.imageRect(image: SIMD2(20, 80), in: SIMD2(240, 180))
        XCTAssertEqual(tall.origin, SIMD2(100, 10))
        XCTAssertEqual(tall.size, SIMD2(40, 160))
        let smaller = viewport.imageRect(image: SIMD2(800, 200), in: SIMD2(200, 100))
        XCTAssertEqual(smaller.size, SIMD2(200, 50))
    }

    func testZoomKeepsTheImagePointUnderThePointer() {
        var state = ProjectionViewport()
        let image = SIMD2(100, 80)
        let size = SIMD2<Double>(400, 320)
        let anchor = SIMD2<Double>(160, 128)
        let before = state.imageRect(image: image, in: size)
        let selected = (anchor - before.origin) / before.size
        state.magnify(by: 2, image: image, in: size, at: anchor)
        let after = state.imageRect(image: image, in: size)
        let kept = (anchor - after.origin) / after.size
        XCTAssertEqual(kept.x, selected.x, accuracy: 0.000001)
        XCTAssertEqual(kept.y, selected.y, accuracy: 0.000001)
        XCTAssertEqual(state.zoom, 2)
    }

    func testPanAndResizeKeepTheImageReachableAndFitRestoresTheWholeView() {
        var state = ProjectionViewport()
        let image = SIMD2(20, 80)
        let initial = SIMD2<Double>(160, 160)
        state.magnify(by: 8, image: image, in: initial)
        state.pan(by: SIMD2(100_000, -100_000), image: image, in: initial)
        let panned = state.imageRect(image: image, in: initial)
        XCTAssertLessThanOrEqual(panned.origin.x, 0)
        XCTAssertGreaterThanOrEqual(panned.origin.x + panned.size.x, initial.x)
        XCTAssertLessThanOrEqual(panned.origin.y, 0)
        XCTAssertGreaterThanOrEqual(panned.origin.y + panned.size.y, initial.y)
        let resized = SIMD2<Double>(640, 80)
        state.resize(image: image, in: resized)
        let rect = state.imageRect(image: image, in: resized)
        XCTAssertEqual(rect.origin.x + rect.size.x / 2, resized.x / 2)
        XCTAssertLessThanOrEqual(rect.origin.y, 0)
        XCTAssertGreaterThanOrEqual(rect.origin.y + rect.size.y, resized.y)
        state.fit()
        XCTAssertEqual(state, ProjectionViewport())
    }

    func testZoomLimitsAndInvalidGesturesDoNotLoseTheView() {
        var state = ProjectionViewport()
        let image = SIMD2(32, 32)
        let size = SIMD2<Double>(200, 200)
        state.magnify(by: 1_000_000, image: image, in: size)
        XCTAssertEqual(state.zoom, ProjectionViewport.maximumZoom)
        let valid = state
        for factor in [Double.nan, .infinity, 0, -2] {
            state.magnify(by: factor, image: image, in: size)
            XCTAssertEqual(state, valid)
        }
        state.pan(by: SIMD2(.nan, 4), image: image, in: size)
        XCTAssertEqual(state, valid)
        state.magnify(by: 0.000001, image: image, in: size)
        XCTAssertEqual(state, ProjectionViewport())
        state.magnify(by: 2, image: .zero, in: size)
        XCTAssertEqual(state, ProjectionViewport())
    }
}
