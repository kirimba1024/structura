import AppKit
import Assets
import CoreGraphics
import PixelUI
import SwiftUI
import XCTest

@testable import Shell

@MainActor final class PixelActionGlyphTests: XCTestCase {
    func testPreparedPixelArtworkCannotReplaceSystemCommandShapesAtEitherScale() throws {
        let image = try XCTUnwrap(PixelImage.rgba(Data([UInt8](repeating: 255, count: 16 * 16 * 4)), width: 16, height: 16))
        var images = ActionIconImages()
        for name in PixelActionSymbols.names {
            images.compact[name] = image
            images.regular[name] = image
            images.large[name] = image
        }
        for name in PixelActionSymbols.canonicalNames.sorted() {
            for scale in [CGFloat(1), CGFloat(2)] {
                let actual = try pixels(name, images: images, scale: scale)
                let native = try pixels(name, images: ActionIconImages(), scale: scale)
                XCTAssertEqual(actual, native, name)
                XCTAssertTrue(stride(from: 3, to: actual.count, by: 4).contains { actual[$0] > 0 }, name)
            }
        }
    }

    func testButtonsKeepTheirSizeHintsAndSelectedDisabledStates() async throws {
        let all = PixelActionSymbols.canonicalNames.sorted()
        for first in stride(from: 0, to: all.count, by: 24) {
            let names = Array(all.dropFirst(first).prefix(24))
            let rows = (names.count + 3) / 4
            let width = 684
            let height = 16 + rows * 32 + (rows - 1) * 4
            let host = NSHostingView(
                rootView: LazyVGrid(columns: Array(repeating: GridItem(.fixed(164), spacing: 4), count: 4), spacing: 4) {
                    ForEach(names, id: \.self) { name in
                        HStack(spacing: 4) {
                            Text(name).font(.system(size: 9)).lineLimit(2).frame(width: 64, height: 28, alignment: .leading)
                            ForEach(0..<3, id: \.self) { state in
                                IconActionButton(
                                    name, title: name, detail: "Interface action", selected: state == 1, disabledReason: state == 2 ? "Unavailable" : nil
                                ) {}
                            }
                        }.padding(2)
                    }
                }.padding(8).background(Appearance.paper).foregroundStyle(Appearance.ink).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: width, height: height)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
            host.layoutSubtreeIfNeeded()
            let buttons = targets(host).filter {
                PixelActionSymbols.names.contains($0.accessibilityHelp()?.split(separator: "\n").first.map(String.init) ?? "")
            }
            XCTAssertEqual(buttons.count, names.count * 3)
            for name in names {
                let matches = buttons.filter { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true }
                XCTAssertEqual(matches.count, 3, name)
                XCTAssertTrue(matches.allSatisfy { abs($0.bounds.width - 28) < 0.5 && abs($0.bounds.height - 28) < 0.5 }, name)
                XCTAssertEqual(matches.filter { $0.accessibilityHelp()?.contains("Unavailable") == true }.count, 1, name)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1, 2] {
                    let image = try XCTUnwrap(
                        NSBitmapImageRep(
                            bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                    image.size = host.bounds.size
                    host.cacheDisplay(in: host.bounds, to: image)
                    try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("command-action-states-\(first/24+1)-\(scale)x.png"))
                }
            }
        }
    }

    func testActionGroupsCaptureSystemSymbols() throws {
        let names = ["cursorarrow", "paintbrush", "eraser", "mountain.2", "magnifyingglass", "cube.transparent", "puzzlepiece.extension", "book"]
        let files = [
            "folder", "square.and.arrow.down", "structura.save", "doc.on.doc", "plus.square.on.square", "doc.on.clipboard", "arrow.uturn.backward",
            "arrow.uturn.forward",
        ]
        let toolbar = VStack(spacing: 4) {
            PixelActionGroup {
                ForEach(names, id: \.self) { name in IconActionButton(name, title: name, detail: "Editor command", selected: name == "cursorarrow") {} }
            }
            PixelActionGroup {
                ForEach(files, id: \.self) { name in IconActionButton(name, title: name, detail: "File command") {} }
            }
            PixelActionGroup {
                IconActionButton("eye", title: "Preview", detail: "Preview") {}
                IconActionButton("checkmark", title: "Apply", detail: "Apply") {}
                IconActionButton("xmark", title: "Cancel", detail: "Cancel") {}
            }
        }.padding(8).background(Appearance.paper).frame(width: 300)
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            for scale in [1, 2] {
                let renderer = ImageRenderer(content: toolbar)
                renderer.scale = CGFloat(scale)
                let image = try XCTUnwrap(renderer.cgImage)
                let representation = NSBitmapImageRep(cgImage: image)
                try XCTUnwrap(representation.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("command-controls-system-\(scale)x.png"))
            }
        }
        for name in names + files {
            XCTAssertNotNil(NSImage(systemSymbolName: PixelActionSymbols.systemSymbol(name), accessibilityDescription: nil), name)
        }
    }

    private func pixels(_ name: String, images: ActionIconImages, scale: CGFloat) throws -> [UInt8] {
        let renderer = ImageRenderer(content: ActionIcon(name, size: 24).environment(\.actionIconImages, images).foregroundStyle(Color.black))
        renderer.scale = scale
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width, Int(24 * scale))
        XCTAssertEqual(image.height, Int(24 * scale))
        return Array(try XCTUnwrap(TexturePixel.rgba(image)))
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }
}
