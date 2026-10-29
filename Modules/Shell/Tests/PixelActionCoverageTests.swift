import AppKit
import PixelUI
import SwiftUI
import XCTest

@MainActor final class PixelActionCoverageTests: XCTestCase {
    func testCommandsAndInlineSymbolChoicesHaveTheirOwnPixels() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent("Modules"),includingPropertiesForKeys: nil,options: .skipsHiddenFiles))
        let quoted = try NSRegularExpression(pattern: #""([a-z][a-z0-9.]*)""#)
        let direct = try NSRegularExpression(pattern: #"(?:IconActionButton|ActionIcon|PixelIconToggle)\(\s*"([a-z][a-z0-9.]*)""#)
        let helper = try NSRegularExpression(pattern: #"func\s+(\w+)\([^\n]*\b(?:symbol|icon):\s*String"#)
        var checked = Set<String>()
        for case let file as URL in files where file.pathExtension == "swift" && !file.pathComponents.contains("Tests") {
            let source = try String(contentsOf: file,encoding: .utf8)
            for match in direct.matches(in: source,range: NSRange(source.startIndex...,in: source)) {
                let name = String(source[try XCTUnwrap(Range(match.range(at: 1),in: source))])
                XCTAssertNotNil(PixelActionSymbols.rows(name),file.lastPathComponent+": "+name)
                checked.insert(name)
            }
            let functions = try helper.matches(in: source,range: NSRange(source.startIndex...,in: source)).map {
                String(source[try XCTUnwrap(Range($0.range(at: 1),in: source))])+"("
            }
            let markers = ["ActionIcon(","IconActionButton(","PixelIconToggle(","ActionLabel(","symbol:"]+functions
            let inline = source.split(separator: "\n").filter { line in markers.contains { line.contains($0) } }.map(String.init)
            for line in inline+symbolBodies(source) {
                let text = String(line)
                for match in quoted.matches(in: text,range: NSRange(text.startIndex...,in: text)) {
                    let name = String(text[try XCTUnwrap(Range(match.range(at: 1),in: text))])
                    guard NSImage(systemSymbolName: name,accessibilityDescription: nil) != nil else { continue }
                    XCTAssertNotNil(PixelActionSymbols.rows(name),file.lastPathComponent+": "+name)
                    checked.insert(name)
                }
            }
        }
        XCTAssertGreaterThan(checked.count,100)
    }

    private func symbolBodies(_ source: String) -> [String] {
        var bodies: [String] = []
        for marker in ["var symbol: String","func symbol("] {
            var cursor = source.startIndex
            while let found = source.range(of: marker,range: cursor..<source.endIndex),
                  let start = source[found.upperBound...].firstIndex(of: "{") {
                var depth = 0,end = start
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
            ["cursorarrow","paintbrush","eraser","mountain.2","magnifyingglass","cube.transparent","puzzlepiece.extension","book"],
            ["move.3d","doc.on.doc","crop","cube","paintbrush.pointed","plus.square.on.square","doc.on.clipboard","camera.viewfinder","curlybraces","square.and.arrow.up","shippingbox.and.arrow.backward","trash"],
            ["info.circle","chart.bar","square.grid.2x2","wand.and.stars"],
            ["arrow.up","arrow.down","equal","water.waves","circle","square"],
            ["scope","viewfinder","camera.viewfinder","selection.pin.in.out"],
            ["house","building.2","mountain.2","puzzlepiece.extension"],
            ["sunrise","sun.max","sunset","moon"]]
        for group in groups {
            let images = try group.map { try XCTUnwrap(PixelActionSymbols.rows($0)) }
            XCTAssertEqual(Set(images).count,group.count,group.joined(separator: ", "))
        }
        XCTAssertEqual(PixelActionSymbols.rows("arrow.clockwise"),PixelActionSymbols.rows("rotate.right"))
        XCTAssertEqual(PixelActionSymbols.rows("arrow.backward"),PixelActionSymbols.rows("arrow.left"))
    }

    func testUnmappedSymbolRemainsVisibleAndTextLabelsKeepContentWidth() throws {
        let renderer = ImageRenderer(content: ActionIcon("unmapped.command").foregroundStyle(.black))
        XCTAssertEqual(try XCTUnwrap(renderer.cgImage).width,16)
        let empty = NSHostingView(rootView: ActionIcon(""))
        XCTAssertEqual(empty.fittingSize,.zero)
        let label = NSHostingView(rootView: ActionLabel("Help",symbol: "questionmark.circle").font(.system(size: 12)).fixedSize())
        XCTAssertGreaterThan(label.fittingSize.width,30)
        XCTAssertLessThan(label.fittingSize.width,64)
        XCTAssertLessThanOrEqual(label.fittingSize.height,28)
    }
}
