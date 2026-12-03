import AppKit
import Assets
import Maps
import MapsCore
import Meshing
import Metal
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MapViewportTests: XCTestCase {
    func testIsometricZoomDuringDragKeepsTheWorldPointThroughRelease() {
        let maps = MapSession()
        maps.shown = true
        maps.chooseMode(.isometric)
        maps.radius = 4
        maps.pinnedCenter = SIMD3(48, 64, 16)
        let size = CGSize(width: 960, height: 320)
        let motion = CGSize(width: 100, height: -40)
        let drag = SIMD2(motion.width / size.width, motion.height / size.height)
        let anchor = SIMD2(0.65, 0.4)
        let original = maps.isometricRegion(size: size)
        let point = original.position(anchor - drag)
        maps.scroll(.zoom(2), size: size, projection: .top, anchor: anchor, dragOffset: drag)
        let zoomed = maps.isometricRegion(size: size)
        XCTAssertEqual(zoomed.span, original.span / 2)
        maps.pan(motion, size: size)
        let released = maps.isometricRegion(size: size)
        let projected = released.coordinates(point)
        XCTAssertEqual(projected.x, anchor.x, accuracy: 1e-10)
        XCTAssertEqual(projected.y, anchor.y, accuracy: 1e-10)
        XCTAssertEqual(released.center, zoomed.panned(drag))
    }

    func testWideAndTallViewportsKeepSquareBlocksAndNavigationAnchorsInAllDirections() {
        let maps = MapSession()
        maps.shown = true
        maps.mode = .projection
        for direction in OrthographicProjection.allCases {
            for size in [CGSize(width: 960, height: 320), CGSize(width: 320, height: 960), CGSize(width: 320, height: 320)] {
                maps.radius = 0.5
                maps.pinnedCenter = SIMD3(48, 64, 16)
                let base = maps.region(direction)
                let region = maps.region(direction, size: size)
                XCTAssertEqual(region.center, base.center)
                XCTAssertEqual(region.span / size.width, region.height / size.height, accuracy: 1e-12)
                XCTAssertEqual(min(region.span, region.height), base.span)
                let anchor = SIMD2(0.95, 0.85)
                let point = region.position(anchor)
                maps.scroll(.zoom(2), size: size, projection: direction, anchor: anchor)
                let zoomed = maps.region(direction, size: size)
                for axis in 0..<3 { XCTAssertEqual(zoomed.position(anchor)[axis], point[axis], accuracy: 1e-9) }
                XCTAssertEqual(maps.region(direction).span, 16)
                let motion = CGSize(width: 30, height: -40)
                let expected = zoomed.panned(SIMD2(motion.width / size.width, motion.height / size.height))
                maps.pan(motion, size: size, projection: direction)
                XCTAssertEqual(maps.pinnedCenter, expected)
                maps.scroll(.zoom(1e20), size: size, projection: direction, anchor: anchor)
                XCTAssertEqual(maps.region(direction).span, 4, accuracy: 1e-9)
            }
        }
    }

    func testOffscreenMapAndItsInputReachEveryEdgeAtOneAndTwoTimesScale() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        session.maps.shown = true
        session.maps.radius = 0.5
        session.maps.creatures = .off
        for size in [CGSize(width: 960, height: 320), CGSize(width: 320, height: 960)] {
            let width = Int(size.width / 10)
            let height = Int(size.height / 10)
            session.maps.pinnedCenter = SIMD3(Double(width) / 2, 0, Double(height) / 2)
            let geometry = MapGeometry(bounds: .init(.zero, .init(x: width - 1, y: 15, z: height - 1)), projection: .top, mode: .surface, plane: 0)
            let pixels = Data(Array(repeating: [UInt8(40), 180, 80, 255], count: width * height).flatMap { $0 })
            let frame = MapFrame(origin: .init(x: 0, z: 0), width: width, pixels: pixels, loaded: 1, total: 1, geometry: geometry)
            let host = NSHostingView(
                rootView: MapCanvas(
                    session: session, frame: frame, image: PixelImage.rgba(pixels, width: width, height: height), projection: .top, usesMetal: false))
            host.frame = CGRect(origin: .zero, size: size)
            await waitForLayout(host)
            func input(_ view: NSView) -> MapScrollInput.Control? {
                view as? MapScrollInput.Control ?? view.subviews.compactMap(input).first
            }
            let control = try XCTUnwrap(input(host))
            XCTAssertEqual(control.convert(control.bounds, to: host), host.bounds)
            for scale in [1, 2] {
                let bitmap = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = size
                host.cacheDisplay(in: host.bounds, to: bitmap)
                for point in [
                    CGPoint(x: 2, y: size.height / 2), CGPoint(x: size.width - 3, y: size.height / 2), CGPoint(x: size.width / 2, y: 2),
                    CGPoint(x: size.width / 2, y: size.height - 3),
                ] {
                    let color = try XCTUnwrap(bitmap.colorAt(x: Int(point.x) * scale, y: Int(point.y) * scale)?.usingColorSpace(.deviceRGB))
                    XCTAssertGreaterThan(color.greenComponent, 0.6)
                    XCTAssertLessThan(color.redComponent, 0.3)
                    XCTAssertLessThan(color.blueComponent, 0.4)
                }
                if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: directory).appendingPathComponent("map-viewport-\(width)x\(height)-\(scale)x.png"))
                }
            }
        }
        await session.shutdown()
    }

    func testMapControlsOverlayTheWholeViewportWithoutHeaderFooterOrBackButton() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.openMap(.top)
        let host = NSHostingView(rootView: MapWorkspace(session: session, usesMetal: false).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 1040, height: 480)
        var gridFrame: CGRect?
        for mode in [MapMode.surface, .slice, .projection, .isometric] {
            session.maps.chooseMode(mode)
            await waitForLayout(host)
            await session.maps.waitUntilIdle()
            await waitForLayout(host)
            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            let views = descendants(host)
            let hints = views.compactMap { $0 as? HoverHintTarget }
            XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix("Back to scene") == true })
            let info = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Document information\n") == true })
            let close = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Close map · M / Esc\n") == true })
            let a = info.convert(info.bounds, to: host)
            let b = close.convert(close.bounds, to: host)
            XCTAssertLessThan(a.minX, b.minX)
            XCTAssertEqual(a.midY, b.midY, accuracy: 0.5)
            XCTAssertGreaterThan(b.minX, host.bounds.width - 80)
            for title in mode == .isometric ? ["Grid"] : mode == .surface ? ["Grid", "Contours", "Entity names"] : ["Grid", "Entity names"] {
                let target = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true })
                let frame = target.convert(target.bounds, to: host)
                XCTAssertEqual(frame.width, 28, accuracy: 0.5)
                if title == "Grid" {
                    if let gridFrame { XCTAssertEqual(frame, gridFrame) } else { gridFrame = frame }
                }
            }
            for input in views.compactMap({ $0 as? MapScrollInput.Control }) {
                XCTAssertEqual(input.convert(input.bounds, to: host), host.bounds)
            }
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("map-overlay-\(mode.rawValue).png"))
            }
        }
        await session.shutdown()
    }

    func testSurfaceStyleAndContoursShareTheTopRowAndReturnAfterProjection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.openMap(.top)
        session.maps.colorStyle = MapColorStyle(coloring: .relief, contours: false)
        let host = NSHostingView(rootView: MapWorkspace(session: session, usesMetal: false).hoverHints())

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func popup(_ title: String) -> PixelPopUpButton? {
            descendants(host).compactMap { $0 as? PixelPopUpButton }.first { $0.accessibilityLabel() == title }
        }
        func hint(_ title: String) -> HoverHintTarget? {
            descendants(host).compactMap { $0 as? HoverHintTarget }.first {
                !$0.visibleRect.isEmpty && ($0.accessibilityHelp() == title || $0.accessibilityHelp()?.hasPrefix(title + "\n") == true)
            }
        }

        for width in [1440, Appearance.minimumWorkspaceWidth] {
            host.frame = CGRect(x: 0, y: 0, width: width, height: 480)
            await waitForLayout(host, when: { popup("Map style") != nil && hint("Map style · Relief") != nil && hint("Contours") != nil })
            let control = try XCTUnwrap(popup("Map style"))
            let style = try XCTUnwrap(hint("Map style · Relief"))
            let surface = try XCTUnwrap(hint(MapMode.surface.title))
            let contours = try XCTUnwrap(hint("Contours"))
            let styleFrame = control.convert(control.bounds, to: host)
            let contoursFrame = contours.convert(contours.bounds, to: host)
            XCTAssertEqual(styleFrame, style.convert(style.bounds, to: host))
            XCTAssertTrue(host.bounds.contains(styleFrame))
            XCTAssertTrue(host.bounds.contains(contoursFrame))
            for frame in [styleFrame, contoursFrame] {
                XCTAssertEqual(frame.width, Appearance.controlHeight, accuracy: 0.5)
                XCTAssertEqual(frame.height, Appearance.controlHeight, accuracy: 0.5)
                XCTAssertEqual(frame.midY, surface.convert(surface.bounds, to: host).midY, accuracy: 0.5)
            }
            XCTAssertEqual(contoursFrame.minX - styleFrame.maxX, Appearance.grid, accuracy: 0.5)
            let cell = try XCTUnwrap(control.cell as? NSPopUpButtonCell)
            XCTAssertEqual(cell.arrowPosition, .noArrow)
            XCTAssertFalse(cell.usesItemFromMenu)
            XCTAssertTrue(cell.menuItem?.title.isEmpty == true)
            XCTAssertNotNil(cell.menuItem?.image)
            XCTAssertEqual(control.itemTitles, ["Material", "Height", "Slope", "Relief"])
            XCTAssertEqual(control.itemArray.map(\.state), [.off, .off, .off, .on])
        }

        let control = try XCTUnwrap(popup("Map style"))
        control.selectItem(withTitle: "Height")
        XCTAssertTrue(control.sendAction(control.action, to: control.target))
        await waitForLayout(host, when: { hint("Map style · Height") != nil })
        XCTAssertEqual(session.maps.colorStyle.coloring, .height)
        XCTAssertEqual(control.itemArray.map(\.state), [.off, .on, .off, .off])
        session.maps.colorStyle.contours = true

        session.selectLocalMap(.projection)
        session.maps.selectProjection(.east)
        await waitForLayout(host, when: { popup("Plane") != nil && popup("Map style") == nil && hint("Contours") == nil })
        XCTAssertEqual(session.maps.projection, .east)
        session.selectLocalMap(.surface)
        await waitForLayout(host, when: { popup("Map style") != nil && hint("Map style · Height") != nil && hint("Contours") != nil })
        XCTAssertEqual(session.maps.projection, .top)
        XCTAssertTrue(session.maps.colorStyle.contours)
        XCTAssertEqual(try XCTUnwrap(popup("Map style")).itemArray.map(\.state), [.off, .on, .off, .off])
        await session.shutdown()
    }

    func testSliceHasThreePlanesAndItsOtherSideKeepsTheExactPlanePanAndZoom() {
        let maps = MapSession()
        maps.chooseMode(.slice)
        XCTAssertEqual(maps.planeDirections.map(\.depthAxis), [0, 1, 2])
        for direction in maps.planeDirections {
            maps.selectProjection(direction)
            maps.setPlane(47)
            maps.pinnedCenter = SIMD3(12, 34, 56)
            maps.radius = 3
            maps.flipSlice()
            XCTAssertEqual(maps.planeSelection, direction)
            XCTAssertNotEqual(maps.projection, direction)
            XCTAssertEqual(maps.projection.depthAxis, direction.depthAxis)
            XCTAssertEqual(maps.effectivePlane, 47)
            XCTAssertEqual(maps.pinnedCenter, SIMD3(12, 34, 56))
            XCTAssertEqual(maps.radius, 3)
            maps.flipSlice()
            XCTAssertEqual(maps.projection, direction)
        }
        maps.chooseMode(.projection)
        XCTAssertEqual(maps.planeDirections, OrthographicProjection.allCases)
    }
}
