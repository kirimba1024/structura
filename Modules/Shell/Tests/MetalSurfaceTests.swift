import AppKit
import Metal
import PixelUI
import QuartzCore
import XCTest

@MainActor final class MetalSurfaceTests: XCTestCase {
    func testVisibilityAndActivityChooseTheSameCadenceForEverySurface() {
        for maximum: Float in [60, 120] {
            for activity: MetalFrameActivity in [.paused, .onDemand, .animation, .interactive] {
                XCTAssertEqual(activity.framesPerSecond(visible: false, maximum: maximum), 0)
            }
            XCTAssertEqual(MetalFrameActivity.paused.framesPerSecond(visible: true, maximum: maximum), 0)
            XCTAssertEqual(MetalFrameActivity.animation.framesPerSecond(visible: true, maximum: maximum), 30)
            XCTAssertEqual(MetalFrameActivity.interactive.framesPerSecond(visible: true, maximum: maximum), maximum)
        }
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
