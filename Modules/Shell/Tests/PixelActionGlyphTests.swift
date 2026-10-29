import AppKit
import CoreGraphics
import PixelUI
import SwiftUI
import XCTest

@MainActor final class PixelActionGlyphTests: XCTestCase {
    func testPrimaryActionsUseDistinctOwnPixelsAtOneAndTwoTimes() throws {
        let required: Set<String> = ["cursorarrow","paintbrush","eraser","mountain.2","magnifyingglass","cube.transparent",
            "puzzlepiece.extension","book","eye","bolt.fill","checkmark","xmark","structura.save"]
        XCTAssertTrue(required.isSubset(of: PixelActionSymbols.names))
        var unique = Set<[UInt16]>()
        for name in PixelActionSymbols.names.sorted() {
            let rows = try XCTUnwrap(PixelActionSymbols.rows(name))
            if PixelActionSymbols.canonicalNames.contains(name) { XCTAssertTrue(unique.insert(rows).inserted,name) }
            XCTAssertEqual(rows.count,16,name)
            let small = try pixels(name,scale: 1),large = try pixels(name,scale: 2)
            XCTAssertGreaterThan(small.filter { $0 != 0 }.count,10,name)
            XCTAssertTrue(small.allSatisfy { $0 == 0 || $0 == 255 },name)
            for y in 0..<16 { for x in 0..<16 { for dy in 0..<2 { for dx in 0..<2 {
                XCTAssertEqual(large[x*2+dx+(y*2+dy)*32],small[x+y*16],name)
            } } } }
        }
        XCTAssertNil(PixelActionSymbols.rows("unmapped.symbol"))
    }

    func testOwnGlyphsKeepTheSharedButtonSizeHintsAndSelectedDisabledStates() async throws {
        let all = PixelActionSymbols.canonicalNames.sorted()
        for first in stride(from: 0,to: all.count,by: 24) {
            let names = Array(all.dropFirst(first).prefix(24)),rows = (names.count+3)/4
            let width = 684,height = 16+rows*32+(rows-1)*4
            let host = NSHostingView(rootView: LazyVGrid(columns: Array(repeating: GridItem(.fixed(164),spacing: 4),count: 4),spacing: 4) {
                ForEach(names,id: \.self) { name in
                    HStack(spacing: 4) {
                        Text(name).font(.system(size: 9)).lineLimit(2).frame(width: 64,height: 28,alignment: .leading)
                        ForEach(0..<3,id: \.self) { state in
                            IconActionButton(name,title: name,detail: "Pixel action",selected: state == 1,disabledReason: state == 2 ? "Unavailable" : nil) {}
                        }
                    }.padding(2)
                }
            }.padding(8).background(Appearance.paper).foregroundStyle(Appearance.ink).hoverHints())
            host.frame = CGRect(x: 0,y: 0,width: width,height: height)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
            host.layoutSubtreeIfNeeded()
            let buttons = targets(host).filter { PixelActionSymbols.names.contains($0.accessibilityHelp()?.split(separator: "\n").first.map(String.init) ?? "") }
            XCTAssertEqual(buttons.count,names.count*3)
            for name in names {
                let matches = buttons.filter { $0.accessibilityHelp()?.hasPrefix(name+"\n") == true }
                XCTAssertEqual(matches.count,3,name)
                XCTAssertTrue(matches.allSatisfy { abs($0.bounds.width-28) < 0.5 && abs($0.bounds.height-28) < 0.5 },name)
                XCTAssertEqual(matches.filter { $0.accessibilityHelp()?.contains("Unavailable") == true }.count,1,name)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1,2] {
                    let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: width*scale,pixelsHigh: height*scale,
                        bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
                    image.size = host.bounds.size;host.cacheDisplay(in: host.bounds,to: image)
                    try XCTUnwrap(image.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("pixel-action-states-\(first/24+1)-\(scale)x.png"))
                }
            }
        }
    }

    private func pixels(_ name: String,scale: CGFloat) throws -> [UInt8] {
        let renderer = ImageRenderer(content: ActionIcon(name).foregroundStyle(Color.black).frame(width: 16,height: 16))
        renderer.scale = scale
        let image = try XCTUnwrap(renderer.cgImage),side = Int(16*scale)
        XCTAssertEqual(image.width,side); XCTAssertEqual(image.height,side)
        var bytes = [UInt8](repeating: 0,count: side*side*4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress,width: side,height: side,bitsPerComponent: 8,bytesPerRow: side*4,
                space: CGColorSpaceCreateDeviceRGB(),bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.interpolationQuality = .none; context.draw(image,in: CGRect(x: 0,y: 0,width: side,height: side))
        }
        return stride(from: 3,to: bytes.count,by: 4).map { bytes[$0] }
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }
}
