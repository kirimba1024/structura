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
            func renderedButtons() -> [HoverHintTarget] {
                targets(host).filter {
                    PixelActionSymbols.names.contains($0.accessibilityHelp()?.split(separator: "\n").first.map(String.init) ?? "")
                }
            }
            await waitForLayout(host, when: { renderedButtons().count == names.count * 3 })
            let buttons = renderedButtons()
            XCTAssertEqual(buttons.count, names.count * 3)
            for name in names {
                let matches = buttons.filter { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true }
                XCTAssertEqual(matches.count, 3, name)
                XCTAssertTrue(matches.allSatisfy { abs($0.bounds.width - 28) < 0.5 && abs($0.bounds.height - 28) < 0.5 }, name)
                XCTAssertEqual(matches.filter { $0.accessibilityHelp()?.contains("Unavailable") == true }.count, 1, name)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1, 2] {
                    let image = try bitmap(from: host, scale: scale)
                    try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("command-action-states-\(first/24+1)-\(scale)x.png"))
                }
            }
        }
    }

    func testActionGroupsCaptureSystemSymbols() async throws {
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
            let host = NSHostingView(rootView: toolbar)
            host.frame.size = host.fittingSize
            await waitForLayout(host)
            for scale in [1, 2] {
                let representation = try bitmap(from: host, scale: scale)
                try XCTUnwrap(representation.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("command-controls-system-\(scale)x.png"))
            }
        }
        for name in names + files {
            XCTAssertNotNil(NSImage(systemSymbolName: PixelActionSymbols.systemSymbol(name), accessibilityDescription: nil), name)
        }
    }

    func testCoreToolsUseMonochromeSystemGlyphsInsideTheirIconAreaAtBothScales() throws {
        for name in ["cursorarrow", "paintbrush", "mountain.2"] {
            XCTAssertEqual(PixelActionSymbols.systemSymbol(name), name)
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil))
            for scale in [1, 2] {
                let renderer = ImageRenderer(content: ActionIcon(name, size: 24).foregroundStyle(Color.black).padding(4))
                renderer.scale = CGFloat(scale)
                let image = try XCTUnwrap(renderer.cgImage)
                let pixels = Array(try XCTUnwrap(TexturePixel.rgba(image)))
                let visible = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0 + 3] != 0 }
                let iconArea = (4 * scale)..<(28 * scale)
                XCTAssertFalse(visible.isEmpty, name)
                XCTAssertTrue(visible.allSatisfy { pixels[$0] == pixels[$0 + 1] && pixels[$0 + 1] == pixels[$0 + 2] }, name)
                XCTAssertTrue(
                    visible.allSatisfy { offset in
                        let pixel = offset / 4
                        return iconArea.contains(pixel % image.width) && iconArea.contains(pixel / image.width)
                    }, name)
            }
        }
    }

    func testApprovedEraseOutlineUsesTheControlTintAtBothSizesAndScales() throws {
        for size in [16, 24] {
            for scale in [1, 2] {
                let red = Color(red: 1, green: 0, blue: 0)
                let icon = ImageRenderer(content: ActionIcon("eraser", size: CGFloat(size)).foregroundStyle(red))
                let fallback = ImageRenderer(content: ActionIcon("eraser", size: CGFloat(size), gameArtwork: true).foregroundStyle(red))
                icon.scale = CGFloat(scale)
                fallback.scale = CGFloat(scale)
                let image = try XCTUnwrap(icon.cgImage)
                XCTAssertEqual(image.width, size * scale)
                XCTAssertEqual(image.height, size * scale)
                let pixels = Array(try XCTUnwrap(TexturePixel.rgba(image)))
                XCTAssertEqual(pixels[3], 0, "The corner of the template is transparent")
                XCTAssertTrue(
                    stride(from: 0, to: pixels.count, by: 4).contains {
                        pixels[$0 + 3] > 180 && pixels[$0] > 150 && pixels[$0 + 1] < 20 && pixels[$0 + 2] < 20
                    }, "The approved contour takes its color from the control")
                let fallbackPixels = try XCTUnwrap(TexturePixel.rgba(XCTUnwrap(fallback.cgImage)))
                XCTAssertNotEqual(Data(pixels), fallbackPixels, "Erase uses the installed template")
            }
        }
    }

    func testAuthorCommandsUseDistinctTintedVectorsAtBothSizesAndScales() throws {
        let distinct: [[CommandIcon]] = [
            [.lighting, .lightingNoon, .exposedBlocks],
            [.goTo, .mapCenter, .mapFollowPlane],
            [.open, .openStructure, .files, .structures],
            [.isometric, .previewModel, .openStructure],
            [.surface, .projection, .slice],
            [.properties, .pasteOptions, .selectionOptions, .restoreSelection],
            [.save, .apply, .cancel, .quit, .delete],
            [.savedTime, .history],
        ]
        XCTAssertEqual(CommandIcon.allCases.count, 98)
        for command in CommandIcon.allCases {
            let image = try XCTUnwrap(command.template, command.rawValue)
            XCTAssertTrue(image.representations.contains { $0 is NSPDFImageRep }, command.rawValue)
            XCTAssertEqual(image.size, NSSize(width: 24, height: 24), command.rawValue)
            XCTAssertTrue(image.isTemplate, command.rawValue)
            XCTAssertNotNil(NSImage(systemSymbolName: command.systemSymbol, accessibilityDescription: nil), command.rawValue)
        }
        for scheme in [ColorScheme.light, .dark] {
            for size in [16, 24] {
                for scale in [1, 2] {
                    var masks: [CommandIcon: Data] = [:]
                    for command in CommandIcon.allCases {
                        let ink = scheme == .dark ? Color.white : .black
                        let renderer = ImageRenderer(
                            content: ActionIcon(command.symbol, size: CGFloat(size)).foregroundStyle(ink).environment(\.colorScheme, scheme))
                        renderer.scale = CGFloat(scale)
                        let image = try XCTUnwrap(renderer.cgImage, command.rawValue)
                        XCTAssertEqual(image.width, size * scale)
                        XCTAssertEqual(image.height, size * scale)
                        let pixels = Array(try XCTUnwrap(TexturePixel.rgba(image)))
                        XCTAssertEqual(pixels[3], 0, command.rawValue)
                        var alpha: [UInt8] = []
                        var colored = false
                        for offset in stride(from: 0, to: pixels.count, by: 4) {
                            alpha.append(pixels[offset + 3])
                            if pixels[offset + 3] > 128, scheme == .dark ? pixels[offset] > 128 : pixels[offset] < 20 { colored = true }
                        }
                        XCTAssertTrue(colored, command.rawValue)
                        masks[command] = Data(alpha)
                    }
                    for group in distinct {
                        XCTAssertEqual(Set(group.compactMap { masks[$0] }).count, group.count, group.map(\.rawValue).joined(separator: ", "))
                    }
                }
            }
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

    private func bitmap(from host: NSView, scale: Int) throws -> NSBitmapImageRep {
        let image = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        image.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }
}
