import AppKit
import PixelUI
import SwiftUI
import XCTest

@MainActor final class HUDSurfaceTests: XCTestCase {
    func testSurfaceRoundsItsCornersAroundTheInnerControlsAndFillsTheMiddle() throws {
        XCTAssertEqual(HUDSurface.radius, Appearance.cornerRadius + Appearance.grid)
        let host = NSHostingView(rootView: Color.clear.frame(width: 120, height: 100).modifier(HUDSurface()))
        host.frame = NSRect(x: 0, y: 0, width: 120, height: 100)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = Double(bitmap.pixelsWide) / host.bounds.width
        func alpha(_ x: Double, _ y: Double) -> CGFloat { bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.alphaComponent ?? 0 }
        for corner in [(0.5, 0.5), (119.5, 0.5), (0.5, 99.5), (119.5, 99.5)] { XCTAssertLessThan(alpha(corner.0, corner.1), 0.05) }
        XCTAssertGreaterThan(alpha(60, 50), 0.3)
        XCTAssertGreaterThan(alpha(60, 0.5), 0.3)
    }
}
