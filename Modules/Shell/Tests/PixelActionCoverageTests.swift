import AppKit
import Assets
import PixelUI
import SwiftUI
import XCTest

@testable import Shell

@MainActor final class PixelActionCoverageTests: XCTestCase {
    func testCommandsAndInlineSymbolChoicesHaveSpecificSystemSymbols() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let files = try XCTUnwrap(
            FileManager.default.enumerator(at: root.appendingPathComponent("Modules"), includingPropertiesForKeys: nil, options: .skipsHiddenFiles))
        let quoted = try NSRegularExpression(pattern: #""([a-z][a-z0-9.]*)""#)
        let direct = try NSRegularExpression(pattern: #"(?:IconActionButton|ActionIcon|PixelIconToggle)\(\s*"([a-z][a-z0-9.]*)""#)
        let helper = try NSRegularExpression(pattern: #"func\s+(\w+)\([^\n]*\b(?:symbol|icon):\s*String"#)
        var checked = Set<String>()
        for case let file as URL in files where file.pathExtension == "swift" && !file.pathComponents.contains("Tests") {
            let source = try String(contentsOf: file, encoding: .utf8)
            for match in direct.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                let name = String(source[try XCTUnwrap(Range(match.range(at: 1), in: source))])
                XCTAssertNotNil(
                    NSImage(systemSymbolName: PixelActionSymbols.systemSymbol(name), accessibilityDescription: nil), file.lastPathComponent + ": " + name)
                checked.insert(name)
            }
            let functions = try helper.matches(in: source, range: NSRange(source.startIndex..., in: source)).map {
                String(source[try XCTUnwrap(Range($0.range(at: 1), in: source))]) + "("
            }
            let markers = ["ActionIcon(", "IconActionButton(", "PixelIconToggle(", "ActionLabel(", "symbol:"] + functions
            let inline = source.split(separator: "\n").filter { line in markers.contains { line.contains($0) } }.map(String.init)
            for line in inline + symbolBodies(source) {
                let text = String(line)
                for match in quoted.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let name = String(text[try XCTUnwrap(Range(match.range(at: 1), in: text))])
                    guard NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil else { continue }
                    XCTAssertNotNil(
                        NSImage(systemSymbolName: PixelActionSymbols.systemSymbol(name), accessibilityDescription: nil), file.lastPathComponent + ": " + name)
                    checked.insert(name)
                }
            }
        }
        XCTAssertEqual(Set(["xmark", "info.circle", "eye"]).subtracting(checked), [])
    }

    private func symbolBodies(_ source: String) -> [String] {
        var bodies: [String] = []
        for marker in ["var symbol: String", "func symbol("] {
            var cursor = source.startIndex
            while let found = source.range(of: marker, range: cursor..<source.endIndex),
                let start = source[found.upperBound...].firstIndex(of: "{")
            {
                var depth = 0
                var end = start
                for index in source[start...].indices {
                    if source[index] == "{" { depth += 1 }
                    if source[index] == "}" { depth -= 1 }
                    end = index
                    if depth == 0 { break }
                }
                bodies.append(String(source[start...end]))
                cursor = source.index(after: end)
            }
        }
        return bodies
    }

    func testNeighbouringToolMeaningsStayDistinct() throws {
        let groups = [
            ["cursorarrow", "paintbrush", "eraser", "mountain.2", "magnifyingglass", "cube.transparent", "puzzlepiece.extension", "book"],
            [
                "move.3d", "doc.on.doc", "crop", "cube", "paintbrush.pointed", "plus.square.on.square", "doc.on.clipboard", "camera.viewfinder", "curlybraces",
                "square.and.arrow.up", "shippingbox.and.arrow.backward", "trash",
            ],
            ["info.circle", "chart.bar", "square.grid.2x2", "wand.and.stars"],
            ["arrow.up", "arrow.down", "equal", "water.waves", "circle", "square"],
            ["scope", "viewfinder", "selection.pin.in.out"],
            ["arrow.uturn.backward", "arrow.uturn.forward", "arrow.uturn.backward.circle", "clock.arrow.circlepath"],
            ["house", "building.2", "mountain.2", "puzzlepiece.extension"],
            ["sunrise", "sun.max", "sunset", "moon"],
        ]
        for group in groups {
            let images = try group.map { name in
                let renderer = ImageRenderer(content: ActionIcon(name, size: 20))
                return try XCTUnwrap(TexturePixel.rgba(try XCTUnwrap(renderer.cgImage)))
            }
            XCTAssertEqual(Set(images).count, group.count, group.joined(separator: ", "))
        }
        XCTAssertEqual(PixelActionSymbols.systemSymbol("camera.viewfinder"), PixelActionSymbols.systemSymbol("viewfinder"))
        XCTAssertEqual(PixelActionSymbols.systemSymbol("arrow.clockwise"), PixelActionSymbols.systemSymbol("rotate.right"))
        XCTAssertEqual(PixelActionSymbols.systemSymbol("arrow.backward"), PixelActionSymbols.systemSymbol("arrow.left"))
    }

    func testEveryKnownCommandHasASpecificNativeSystemSymbol() {
        let outside = "folder.fill"
        XCTAssertNil(PixelActionSymbols.definition(outside))
        XCTAssertEqual(PixelActionSymbols.systemSymbol(outside), outside)
        let actual = ImageRenderer(content: ActionIcon(outside, size: 20))
        let expected = ImageRenderer(
            content: Image(systemName: outside).font(.system(size: 16, weight: .medium)).symbolRenderingMode(.monochrome).frame(width: 20, height: 20))
        XCTAssertNotNil(actual.cgImage)
        XCTAssertNotNil(expected.cgImage)
        XCTAssertEqual(actual.cgImage.flatMap(TexturePixel.rgba), expected.cgImage.flatMap(TexturePixel.rgba))
        for name in PixelActionSymbols.names.sorted() {
            let system = PixelActionSymbols.systemSymbol(name)
            XCTAssertNotNil(NSImage(systemSymbolName: system, accessibilityDescription: nil), name + ": " + system)
            if !name.hasPrefix("questionmark") { XCTAssertFalse(system.hasPrefix("questionmark"), name) }
        }
        for name in ["folder", "structura.save", "camera", "eyedropper", "eraser"] {
            XCTAssertNil(ActionIconImages().image(name, size: 20))
            let renderer = ImageRenderer(content: ActionIcon(name, size: 20))
            XCTAssertNotNil(renderer.cgImage, name)
        }
    }

    func testOriginalGameArtworkKeepsPriorityWhenExplicitlyRequested() throws {
        let image = try XCTUnwrap(PixelImage.rgba(Data([UInt8](repeating: 255, count: 16 * 16 * 4)), width: 16, height: 16))
        var images = ActionIconImages()
        images.compact["heart.fill"] = image
        let game = ImageRenderer(content: ActionIcon("heart.fill", size: 16, gameArtwork: true).environment(\.actionIconImages, images))
        let original = ImageRenderer(
            content: Image(decorative: image, scale: 1).renderingMode(.original).resizable().interpolation(.none).frame(width: 16, height: 16))
        let rendered = try XCTUnwrap(game.cgImage)
        let expected = try XCTUnwrap(original.cgImage)
        XCTAssertEqual(TexturePixel.rgba(rendered), TexturePixel.rgba(expected))
        let fallback = ImageRenderer(content: ActionIcon("heart.fill", size: 16, gameArtwork: true))
        let system = ImageRenderer(content: ActionIcon("heart.fill", size: 16))
        XCTAssertEqual(fallback.cgImage.flatMap(TexturePixel.rgba), system.cgImage.flatMap(TexturePixel.rgba))
    }

    func testUnmappedSymbolRemainsVisibleAndTextLabelsKeepContentWidth() throws {
        let renderer = ImageRenderer(content: ActionIcon("unmapped.command", size: 20).foregroundStyle(.black))
        XCTAssertEqual(try XCTUnwrap(renderer.cgImage).width, 20)
        let empty = NSHostingView(rootView: ActionIcon(""))
        XCTAssertEqual(empty.fittingSize, .zero)
        let label = NSHostingView(rootView: ActionLabel("Help", symbol: "questionmark.circle").font(.system(size: 12)).fixedSize())
        XCTAssertGreaterThan(label.fittingSize.width, 30)
        XCTAssertLessThan(label.fittingSize.width, 64)
        XCTAssertLessThanOrEqual(label.fittingSize.height, 28)
    }
}
