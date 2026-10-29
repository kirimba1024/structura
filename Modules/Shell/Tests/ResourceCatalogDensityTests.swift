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
        var metrics: [[String:Any]] = []
        for width in [304,320,416] { for height in [480,650] {
            let browser = ResourceBrowserSession(materials: materials,kind: nil)
            await browser.update()
            let host = NSHostingView(rootView: ResourceBrowser(browser: browser,selected: "",showsHeader: false,embedded: true,
                showsNames: true,allows3DPreviews: false,choose: { _ in }).hoverHints())
            host.frame = CGRect(x: 0,y: 0,width: width,height: height)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(180))
            host.layoutSubtreeIfNeeded()
            let cells = targets(host).filter {
                $0.accessibilityHelp()?.split(separator: "\n").contains(where: { $0.hasPrefix("minecraft:") }) == true && !$0.visibleRect.isEmpty
            }
            let whole = cells.filter { $0.visibleRect.width >= $0.bounds.width-0.5 && $0.visibleRect.height >= $0.bounds.height-0.5 }
            let maximum = try XCTUnwrap(cells.map(\.bounds.height).max())
            XCTAssertLessThanOrEqual(maximum,64,"\(width) × \(height): names must sit close to their icons")
            XCTAssertGreaterThanOrEqual(whole.count,height == 480 ? 20 : 28,"\(width) × \(height)")
            XCTAssertTrue(cells.allSatisfy { $0.bounds.width >= 28 && $0.bounds.height >= 44 })
            XCTAssertFalse(browser.models)
            metrics.append(["width":width,"height":height,"whole_cells":whole.count,"partly_visible_cells":cells.count,"maximum_cell_height":maximum])
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1,2] {
                    let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: width*scale,pixelsHigh: height*scale,
                        bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
                    image.size = host.bounds.size
                    host.cacheDisplay(in: host.bounds,to: image)
                    let name = "catalog-density-\(width)x\(height)-\(scale)x.png"
                    try XCTUnwrap(image.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                }
                let data = try JSONSerialization.data(withJSONObject: metrics,options: [.prettyPrinted,.sortedKeys])
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("catalog-density.json"))
            }
        } }
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }
}
