import AppKit
import Atlas
import AtlasCore
import Observation
import PixelUI
import SwiftUI
import Synchronization
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorldAtlasPresentationTests: XCTestCase {
    func testAtlasPointerKeepsHoverCoordinatesDuringPanAndPassesTheDoubleClickPosition() throws {
        let view = WorldAtlasPointerView(frame: CGRect(x: 0, y: 0, width: 720, height: 480))
        view.wantsLayer = true
        var hover: CGPoint?
        var destinations: [CGPoint] = []
        var pan: SIMD2<Double>?
        view.hover = { hover = $0 }
        view.navigate = { destinations.append($0) }
        view.pan = { pan = $0 }
        func event(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int = 1) throws -> NSEvent {
            let point = view.convert(point, to: nil)
            if type == .mouseEntered || type == .mouseExited {
                return try XCTUnwrap(
                    NSEvent.enterExitEvent(
                        with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, trackingNumber: 0,
                        userData: nil))
            }
            return try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1
                ))
        }
        for scale: CGFloat in [1, 2] {
            destinations = []
            view.layer?.contentsScale = scale
            view.mouseEntered(with: try event(.mouseEntered, at: .init(x: 100, y: 120)))
            XCTAssertEqual(hover, .init(x: 100, y: 120))
            view.mouseDown(with: try event(.leftMouseDown, at: .init(x: 100, y: 120)))
            view.mouseDragged(with: try event(.leftMouseDragged, at: .init(x: 130, y: 140)))
            XCTAssertEqual(hover, .init(x: 130, y: 140))
            XCTAssertEqual(pan, .init(30, 20))
            view.mouseUp(with: try event(.leftMouseUp, at: .init(x: 132, y: 144)))
            XCTAssertEqual(pan, .init(2, 4))
            XCTAssertEqual(hover, .init(x: 132, y: 144))
            let start = CGPoint(x: 330, y: 220)
            let near = CGPoint(x: 332, y: 220)
            view.mouseDown(with: try event(.leftMouseDown, at: start, clicks: 2))
            view.mouseDragged(with: try event(.leftMouseDragged, at: near, clicks: 2))
            XCTAssertTrue(destinations.isEmpty)
            XCTAssertEqual(pan, .init(2, 4))
            view.mouseUp(with: try event(.leftMouseUp, at: near, clicks: 2))
            XCTAssertEqual(destinations, [near])

            view.mouseDown(with: try event(.leftMouseDown, at: start, clicks: 2))
            view.mouseDragged(with: try event(.leftMouseDragged, at: .init(x: 334, y: 220), clicks: 2))
            XCTAssertEqual(pan, .init(4, 0))
            view.mouseDragged(with: try event(.leftMouseDragged, at: start, clicks: 2))
            XCTAssertEqual(pan, .init(-4, 0))
            view.mouseUp(with: try event(.leftMouseUp, at: start, clicks: 2))
            XCTAssertEqual(destinations, [near])
            XCTAssertTrue(view.acceptsFirstMouse(for: nil))
            view.mouseExited(with: try event(.mouseExited, at: .zero))
            XCTAssertNil(hover)
        }
    }

    func testAtlasFocusLossKeepsDeliveredPanAndDiscardsTheOldRelease() throws {
        let view = WorldAtlasPointerView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        defer { window.contentView = nil }
        let other = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        var pan = SIMD2<Double>.zero
        var hover: CGPoint?
        var destinations: [CGPoint] = []
        view.pan = { pan += $0 }
        view.hover = { hover = $0 }
        view.navigate = { destinations.append($0) }

        func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: view.convert(.init(x: x, y: 20), to: nil), modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                    eventNumber: 1, clickCount: 2, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, 20))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: other)
        view.mouseDragged(with: try event(.leftMouseDragged, 40))
        XCTAssertEqual(pan, .init(20, 0))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertNil(hover)
        view.mouseDragged(with: try event(.leftMouseDragged, 50))
        view.mouseUp(with: try event(.leftMouseUp, 60))
        XCTAssertEqual(pan, .init(20, 0))
        XCTAssertNil(hover)

        view.mouseDown(with: try event(.leftMouseDown, 20))
        NotificationCenter.default.post(name: NSWindow.willBeginSheetNotification, object: window)
        view.mouseUp(with: try event(.leftMouseUp, 20))
        XCTAssertTrue(destinations.isEmpty)
        view.mouseDown(with: try event(.leftMouseDown, 20))
        view.mouseUp(with: try event(.leftMouseUp, 20))
        XCTAssertEqual(destinations, [.init(x: 20, y: 20)])
    }

    func testPointerUpdatesDoNotInvalidateTheMapWorkspace() {
        let session = DocumentSession(options: try! LaunchOptions(["--no-cache", "--diagnostics", "off"]))
        let pointer = WorldAtlasPointer()
        let workspace = WorldAtlasWorkspace(session: session, pointer: pointer)
        let changes = Mutex(0)
        withObservationTracking {
            _ = workspace.body
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        for index in 0..<100 { pointer.point = CGPoint(x: index, y: index) }
        XCTAssertEqual(changes.withLock { $0 }, 0)
    }

    func testPartialCoverageBlendsOnceAndKnownEmptyClearsThePreviousImage() throws {
        let image = try terrain()
        XCTAssertEqual(image.known[0], 128)
        XCTAssertEqual(image.rgba[3], 255)
        for paper: SIMD4<Float> in [.init(1, 1, 1, 1), .init(0, 0, 0, 1)] {
            let bitmap = try XCTUnwrap(WorldAtlasRaster.bitmap(image, paper: paper))
            for scale in [1, 2] {
                let side = image.key.side * scale
                let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
                let context = try XCTUnwrap(
                    CGContext(
                        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0, 1, 0, 1])))
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                context.interpolationQuality = .none
                context.draw(bitmap, in: CGRect(x: 0, y: 0, width: side, height: side))
                let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                func color(_ x: Int) -> SIMD3<Double> {
                    let offset = x * scale * 4
                    return SIMD3(Double(bytes[offset]), Double(bytes[offset + 1]), Double(bytes[offset + 2])) / 255
                }
                let partial = color(0)
                XCTAssertEqual(partial.x, 128.0 / 255, accuracy: 0.01)
                XCTAssertEqual(partial.y, 127.0 / 255, accuracy: 0.01)
                XCTAssertEqual(partial.z, 0, accuracy: 0.01)
                let empty = color(1)
                XCTAssertEqual(empty.x, Double(paper.x), accuracy: 0.01)
                XCTAssertEqual(empty.y, Double(paper.y), accuracy: 0.01)
                XCTAssertEqual(empty.z, Double(paper.z), accuracy: 0.01)
                let missing = color(2)
                XCTAssertEqual(missing.x, 0, accuracy: 0.01)
                XCTAssertEqual(missing.y, 1, accuracy: 0.01)
                XCTAssertEqual(missing.z, 0, accuracy: 0.01)
                let translucent = color(3)
                XCTAssertEqual(translucent.x, 0.5 + 0.5 * Double(paper.x), accuracy: 0.01)
                XCTAssertEqual(translucent.y, 0.5 * Double(paper.y), accuracy: 0.01)
                XCTAssertEqual(translucent.z, 0.5 * Double(paper.z), accuracy: 0.01)
            }
        }
    }

    func testIntermediateOverviewRemainsVisibleUnderSparseFinerSamples() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = String(repeating: "a", count: 64)
        func overview(step: Int, fill: Bool = false, point: SIMD2<Int>, rgba: [UInt8]) throws -> AtlasOverview {
            let side = 64 / step
            var pixels = Data(repeating: 0, count: side * side * 4)
            for index in 0..<(side * side) where fill || index == point.x + point.y * side {
                for c in 0..<4 { pixels[index * 4 + c] = rgba[c] }
            }
            return try JSONDecoder().decode(
                AtlasOverview.self,
                from: JSONSerialization.data(withJSONObject: [
                    "sourceKey": source, "origin": [0, 0], "step": step, "width": side, "height": side,
                    "rgba": pixels.base64EncodedString(), "knownSourceCells": 256,
                ]))
        }
        let coarse = try overview(step: 16, fill: true, point: .zero, rgba: [0, 0, 255, 255])
        let middle = try overview(step: 8, point: .init(2, 4), rgba: [255, 0, 0, 255])
        let fine = try overview(step: 4, point: .init(12, 8), rgba: [0, 255, 0, 255])
        let index = WorldAtlasIndex(sourceKey: source, level: 2, side: 256, bounds: [0, 0, 63, 63], columns: 1, totalTiles: 1)
        let events: [WorldAtlasEvent] = [.indexed(index), .overview(coarse), .overview(middle), .overview(fine)]
        var text = "#!/usr/bin/env python3\nimport base64,time\n"
        for event in events {
            let data = Data("STRUCTURA_ATLAS ".utf8) + (try JSONEncoder().encode(event))
            text += "print(base64.b64decode('" + data.base64EncodedString() + "').decode(),flush=True)\n"
        }
        text += "time.sleep(10)\n"
        let executable = root.appendingPathComponent("overview.py")
        try text.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off"]))
        session.atlas.open(
            WorldAtlasRequest(
                world: root.appendingPathComponent("world"), client: root.appendingPathComponent("client.jar"),
                cache: root.appendingPathComponent("cache")), executable: executable)
        for _ in 0..<100 {
            if session.atlas.overviews.count == 3 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.atlas.overviews.count, 3)
        session.atlas.cancel()
        await WorldAtlasProcess.waitUntilIdle()
        session.atlas.viewport = WorldAtlasViewport(center: SIMD2(31.5, 31.5), blocksPerPoint: 0.25)
        let host = NSHostingView(rootView: WorldAtlasWorkspace(session: session).preferredColorScheme(.light))
        host.frame = CGRect(x: 0, y: 0, width: 304, height: 304)
        host.appearance = NSAppearance(named: .aqua)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 304 * scale, pixelsHigh: 304 * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let path = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: path).appendingPathComponent("atlas-retained-overview-\(scale)x.png"))
            }
            func color(_ x: Int, _ y: Int) throws -> NSColor {
                try XCTUnwrap(bitmap.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.deviceRGB))
            }
            let retained = try color(106, 170)
            XCTAssertGreaterThan(retained.redComponent, 0.8)
            XCTAssertLessThan(retained.blueComponent, 0.2)
            let transition = try color(90, 170)
            XCTAssertGreaterThan(transition.redComponent, 0.2)
            XCTAssertLessThan(transition.redComponent, 0.8)
            XCTAssertGreaterThan(transition.blueComponent, 0.2)
            let refined = try color(226, 162)
            XCTAssertGreaterThan(refined.greenComponent, 0.8)
            let base = try color(186, 226)
            XCTAssertGreaterThan(base.blueComponent, 0.8)
        }
        XCTAssertNil(host.window)
        await session.shutdown()
    }

    private func terrain() throws -> WorldAtlasImage {
        var accumulator = AtlasTileAccumulator(key: try AtlasTileKey(x: 0, z: 0, level: 5, side: 128))
        func add(x: Int, z: Int, color: SIMD4<Float>) throws {
            var surface = AtlasSurface()
            surface.colors = .init(repeating: color, count: 256)
            try accumulator.add(surface, at: .init(x: x, z: z))
        }
        try add(x: 0, z: 0, color: .init(1, 0, 0, 1))
        try add(x: 1, z: 0, color: .init(1, 0, 0, 1))
        for z in 0...1 {
            for x in 2...3 { try add(x: x, z: z, color: .zero) }
            for x in 6...7 { try add(x: x, z: z, color: .init(0.5, 0, 0, 0.5)) }
        }
        return WorldAtlasImage(accumulator.finish(sourceKey: String(repeating: "a", count: 64), columns: 10))
    }
}
