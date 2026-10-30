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
            let minimumHeight = try XCTUnwrap(cells.map(\.bounds.height).min())
            XCTAssertLessThanOrEqual(maximum-minimumHeight,0.5,"Cards in the same grid must keep aligned edges")
            XCTAssertLessThanOrEqual(maximum,64,"\(width) × \(height): names must sit close to their icons")
            let minimum = width == 416 ? (height == 480 ? 25 : 35) : (height == 480 ? 20 : 28)
            XCTAssertGreaterThanOrEqual(whole.count,minimum,"\(width) × \(height)")
            XCTAssertTrue(cells.allSatisfy { $0.bounds.width >= 28 && $0.bounds.height >= 44 })
            for cell in cells {
                XCTAssertEqual(cell.bounds.width,48,accuracy: 0.5)
                XCTAssertEqual(cell.bounds.height,62,accuracy: 0.5)
            }
            XCTAssertFalse(browser.models)
            metrics.append(["width":width,"height":height,"whole_cells":whole.count,"partly_visible_cells":cells.count,"maximum_cell_height":maximum,"minimum_cell_height":minimumHeight])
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
