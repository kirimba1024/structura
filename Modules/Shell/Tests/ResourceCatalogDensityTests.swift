import AppKit
import Assets
import DataUI
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@MainActor final class ResourceCatalogDensityTests: XCTestCase {
    func testNamedCatalogKeepsReadableIconsAndShowsMoreWholeCellsInSmallPanels() async throws {
        let materials = try TestResources.materials()
        var metrics: [[String: Any]] = []
        for width in [304, 320, 416] {
            for height in [480, 650] {
                let browser = ResourceBrowserSession(materials: materials, kind: nil)
                await browser.update()
                let host = NSHostingView(
                    rootView: ResourceBrowser(
                        browser: browser, selected: "", showsHeader: false, embedded: true,
                        showsNames: true, allows3DPreviews: false, choose: { _ in }
                    ).hoverHints())
                host.frame = CGRect(x: 0, y: 0, width: width, height: height)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(180))
                host.layoutSubtreeIfNeeded()
                let cells = targets(host).filter {
                    $0.accessibilityHelp()?.split(separator: "\n").contains(where: { $0.hasPrefix("minecraft:") }) == true && !$0.visibleRect.isEmpty
                }
                let whole = cells.filter { $0.visibleRect.width >= $0.bounds.width - 0.5 && $0.visibleRect.height >= $0.bounds.height - 0.5 }
                let lastVisibleEdge = try XCTUnwrap(cells.map { $0.convert($0.visibleRect, to: host).maxY }.max())
                XCTAssertLessThanOrEqual(CGFloat(height) - lastVisibleEdge, 16, "The grid must use the available height")
                if width == 416, height == 650 {
                    XCTAssertGreaterThan(whole.count, 36, "A tall panel must not stop after a fixed 36-item page")
                    XCTAssertGreaterThan(browser.pageSize, 36)
                }
                let previous = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Previous page\n") == true })
                XCTAssertLessThanOrEqual(previous.convert(previous.bounds, to: host).maxY, 48, "Navigation belongs beside Search")
                let maximum = try XCTUnwrap(cells.map(\.bounds.height).max())
                let minimumHeight = try XCTUnwrap(cells.map(\.bounds.height).min())
                XCTAssertLessThanOrEqual(maximum - minimumHeight, 0.5, "Cards in the same grid must keep aligned edges")
                XCTAssertLessThanOrEqual(maximum, 64, "\(width) × \(height): names must sit close to their icons")
                let minimum = width == 416 ? (height == 480 ? 25 : 35) : (height == 480 ? 20 : 28)
                XCTAssertGreaterThanOrEqual(whole.count, minimum, "\(width) × \(height)")
                XCTAssertTrue(cells.allSatisfy { $0.bounds.width >= 28 && $0.bounds.height >= 44 })
                for cell in cells {
                    XCTAssertEqual(cell.bounds.width, 48, accuracy: 0.5)
                    XCTAssertEqual(cell.bounds.height, 62, accuracy: 0.5)
                }
                XCTAssertFalse(browser.models)
                metrics.append([
                    "width": width, "height": height, "whole_cells": whole.count, "partly_visible_cells": cells.count, "maximum_cell_height": maximum,
                    "minimum_cell_height": minimumHeight,
                    "page_size": browser.pageSize, "bottom_gap": CGFloat(height) - lastVisibleEdge,
                ])
                if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    for scale in [1, 2] {
                        let image = try XCTUnwrap(
                            NSBitmapImageRep(
                                bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                bitsPerPixel: 0))
                        image.size = host.bounds.size
                        host.cacheDisplay(in: host.bounds, to: image)
                        let name = "catalog-density-\(width)x\(height)-\(scale)x.png"
                        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                    }
                    let data = try JSONSerialization.data(withJSONObject: metrics, options: [.prettyPrinted, .sortedKeys])
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("catalog-density.json"))
                }
            }
        }
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }

    func testResourcePopoverGrowsWithResultsAndKeepsItsChromeInsideTheLimit() async throws {
        let guide = ResourceGuide(
            entries: (0..<36).map {
                .init(id: "example:tile_\($0)", name: "Tile \($0)", kinds: ["block"], description: "", tags: [], properties: [:])
            })
        let materials = MaterialLibrary(textures: [], layers: [:], guide: guide)
        let browser = ResourceBrowserSession(materials: materials, kind: "block", waitForSearch: {})
        let view = NSHostingView(rootView: ResourceBrowser(browser: browser, selected: "", allows3DPreviews: false, choose: { _ in }).hoverHints())
        view.frame = CGRect(x: 0, y: 0, width: 416, height: 800)
        var heights: [CGFloat] = []
        for (query, total) in [("", 36), ("Tile 17", 1), ("missing resource", 0)] {
            browser.search = query
            await browser.update()
            for _ in 0..<12 {
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            view.frame.size = view.fittingSize
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(browser.content?.total, total)
            if total <= 1 {
                XCTAssertFalse(targets(view).contains { $0.accessibilityHelp()?.hasPrefix("Previous page\n") == true })
            }
            XCTAssertLessThanOrEqual(view.fittingSize.height, 496.5)
            heights.append(view.fittingSize.height)
            for target in targets(view) where !target.visibleRect.isEmpty {
                let rect = target.convert(target.visibleRect, to: view)
                XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                XCTAssertLessThanOrEqual(rect.maxX, 416.5)
                XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
                XCTAssertLessThanOrEqual(rect.maxY, view.bounds.height + 0.5)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("resource-popover-\(total).png"))
            }
        }
        XCTAssertLessThan(heights[1], heights[0] - 100, "One match must not reserve the height of a full catalog")
        XCTAssertLessThan(heights[2], heights[0] - 100)
    }

    func testContentSizedPanelHasAUsefulInitialHeightBeforeMeasurement() {
        let view = NSHostingView(
            rootView: ContentSizedScrollView(maximumHeight: 300) {
                Color.clear.frame(height: 500)
            }.frame(width: 200))
        XCTAssertGreaterThan(view.fittingSize.height, 100)
        XCTAssertLessThanOrEqual(view.fittingSize.height, 300)
    }

    func testContentSizedPanelCompressesItsScrollAreaBeforeItsHeaderAndFooter() async throws {
        let view = NSHostingView(
            rootView: VStack(spacing: 0) {
                Text("Header").frame(height: 28).hoverHint("panel.header")
                ContentSizedScrollView(maximumHeight: 300) { Color.clear.frame(height: 500) }
                Text("Footer").frame(height: 28).hoverHint("panel.footer")
            }.frame(width: 200, height: 180).hoverHints())
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 180)
        for _ in 0..<6 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        for key in ["panel.header", "panel.footer"] {
            let target = try XCTUnwrap(targets(view).first { $0.accessibilityHelp() == key })
            let rect = target.convert(target.bounds, to: view)
            XCTAssertGreaterThanOrEqual(rect.minY, -0.5, key)
            XCTAssertLessThanOrEqual(rect.maxY, 180.5, key)
            XCTAssertEqual(rect.height, 28, accuracy: 0.5, key)
        }
    }
}
