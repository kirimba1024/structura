import AppKit
import Metal
import PixelUI
import QuartzCore
import XCTest
import simd

@testable import Shell

@MainActor final class MetalSurfaceTests: XCTestCase {
    func testVisibilityAndActivityChooseTheSameCadenceForEverySurface() {
        for maximum: Float in [60, 120] {
            for activity: MetalFrameActivity in [.paused, .onDemand, .animation, .interactive] {
                XCTAssertEqual(activity.framesPerSecond(visible: false, maximum: maximum), 0)
            }
            XCTAssertEqual(MetalFrameActivity.paused.framesPerSecond(visible: true, maximum: maximum), 0)
            XCTAssertEqual(MetalFrameActivity.animation.framesPerSecond(visible: true, maximum: maximum), 30)
            XCTAssertEqual(MetalFrameActivity.interactive.framesPerSecond(visible: true, maximum: maximum), maximum)
            XCTAssertEqual(MetalFrameActivity.interactive.framesPerSecond(visible: true, maximum: maximum, active: false), 30)
        }
    }

    func testCameraKeepsEvenMovementWhenDisplayCallbacksArriveInBursts() {
        var clock = MetalFrameClock()
        var camera = FlightCamera()
        camera.keys = [ViewportKey.w]
        let origin = camera.position
        let direction = simd_normalize(SIMD3<Double>(camera.forward))
        for index in 0...120 {
            let seconds = Double(index) / 120
            let callback = 10 + seconds + (index.isMultiple(of: 2) ? 0 : 0.006)
            let timing = clock.advance(callback: callback, presentation: 10.04 + seconds)
            _ = camera.advance(seconds: timing.seconds, time: callback, fast: false)
            let expected = origin + direction * camera.speed * seconds
            XCTAssertEqual(camera.position.x, expected.x, accuracy: 0.000001)
            XCTAssertEqual(camera.position.y, expected.y, accuracy: 0.000001)
            XCTAssertEqual(camera.position.z, expected.z, accuracy: 0.000001)
            if index == 1 { XCTAssertEqual(timing.requestMilliseconds ?? 0, 1000 / 120 + 6, accuracy: 0.000001) }
        }
    }

    func testResumedOrInvalidPresentationClockDoesNotMoveTheCamera() {
        var clock = MetalFrameClock()
        XCTAssertEqual(clock.advance(callback: 10, presentation: 10.08).seconds, 0)
        XCTAssertEqual(clock.advance(callback: 10.03, presentation: 10.11).seconds, 0.03, accuracy: 0.000001)
        XCTAssertEqual(clock.advance(callback: .nan, presentation: .infinity).seconds, 0)
        let resumed = clock.advance(callback: 100, presentation: 100.04)
        XCTAssertEqual(resumed.seconds, 0)
        XCTAssertNil(resumed.requestMilliseconds)
        XCTAssertEqual(clock.advance(callback: 100.008, presentation: 100.03).seconds, 0)
        XCTAssertEqual(clock.advance(callback: 100.012, presentation: 100.035).seconds, 0)
        XCTAssertEqual(clock.advance(callback: 100.016, presentation: 100.05).seconds, 0.01, accuracy: 0.000001)
        clock = MetalFrameClock()
        XCTAssertEqual(clock.advance(callback: 200, presentation: 200.04).seconds, 0)
    }

    func testUnchangedGeometryDoesNotInvalidateTheLayerAndResizingHasNoImplicitAnimation() {
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 240, height: 180))
        let surface = MetalSurface()
        surface.install(in: view, device: MTLCreateSystemDefaultDevice(), frameSlots: 3)
        XCTAssertTrue(surface.resize())
        for _ in 0..<100 { XCTAssertFalse(surface.resize()) }
        XCTAssertEqual(surface.layer.drawableSize, view.bounds.size)
        XCTAssertTrue(surface.layer.actions?["bounds"] is NSNull)
        XCTAssertTrue(surface.layer.actions?["position"] is NSNull)
        view.frame.size.width += 10
        XCTAssertTrue(surface.resize())
        XCTAssertFalse(surface.resize())
        surface.disconnect()
    }
}
