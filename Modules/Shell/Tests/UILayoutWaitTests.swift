import AppKit
import Observation
import SwiftUI
import XCTest

@MainActor final class UILayoutWaitTests: XCTestCase {
    func testQueuedUIChangesAreLaidOutBeforeTheWaitCompletes() async {
        let view = LayoutProbe(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        view.needsLayout = true
        let update = Task { @MainActor in
            view.frame.size = CGSize(width: 80, height: 40)
            view.needsLayout = true
        }
        await waitForLayout(view)
        XCTAssertEqual(view.frame.size, CGSize(width: 80, height: 40))
        XCTAssertEqual(view.lastLayoutSize, view.bounds.size)
        XCTAssertEqual(view.bitmapRequests, 0)
        await update.value
    }

    func testSwiftUIStateChangesReachTheRenderedPixels() async throws {
        let state = RenderState()
        let host = NSHostingView(rootView: RenderSample(state: state))
        host.frame = CGRect(x: 0, y: 0, width: 64, height: 48)
        var pixel: NSColor?
        await waitForLayout(
            host,
            until: { bitmap in
                pixel = bitmap.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB)
                return pixel.map { $0.blueComponent > $0.redComponent } ?? false
            })
        let update = Task { @MainActor in state.red = true }
        await waitForLayout(
            host,
            until: { bitmap in
                pixel = bitmap.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB)
                return pixel.map { $0.redComponent > $0.blueComponent } ?? false
            })
        let rendered = try XCTUnwrap(pixel)
        XCTAssertGreaterThan(rendered.redComponent, rendered.blueComponent)
        await update.value
    }

    func testNativeStateReadinessCanFollowAnEarlierLayoutWithoutCapturingPixels() async {
        let view = LayoutProbe(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        let update = Task { @MainActor in
            await waitForLayout(view)
            view.frame.size = CGSize(width: 80, height: 40)
            view.needsLayout = true
        }
        await waitForLayout(view, when: { view.lastLayoutSize == CGSize(width: 80, height: 40) })
        XCTAssertEqual(view.lastLayoutSize, view.bounds.size)
        XCTAssertEqual(view.bitmapRequests, 0)
        await update.value
    }
}

@MainActor @Observable private final class RenderState {
    var red = false
}

private struct RenderSample: View {
    let state: RenderState
    var body: some View { state.red ? Color.red : Color.blue }
}

@MainActor private final class LayoutProbe: NSView {
    private(set) var lastLayoutSize: CGSize?
    private(set) var bitmapRequests = 0

    override func bitmapImageRepForCachingDisplay(in rect: NSRect) -> NSBitmapImageRep? {
        bitmapRequests += 1
        return super.bitmapImageRepForCachingDisplay(in: rect)
    }

    override func layout() {
        super.layout()
        lastLayoutSize = bounds.size
    }
}
