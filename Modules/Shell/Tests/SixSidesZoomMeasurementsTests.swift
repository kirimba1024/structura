import Analysis
import AppKit
import Concurrency
import CryptoKit
import Foundation
import Meshing
import PixelUI
import SwiftUI
import XCTest

@testable import Shell

@MainActor final class SixSidesZoomMeasurementsTests: XCTestCase {
    private struct Zoom: Encodable {
        let side: String
        let paneWidth: CGFloat
        let paneHeight: CGFloat
        let scale: Double
        let eventMilliseconds: Double
        let bindingMilliseconds: Double
        let bitmapMilliseconds: Double
        let pixelsSHA256: String
    }

    private struct Layout: Encodable {
        let cells: Int
        let panelHeight: Int
        let panelWidth: Int
        let fitPixelsSHA256: String
        let projectionJobs: Int
        let firstZooms: [Zoom]
    }

    func testFirstWheelZoomRendersAllSixReadyProjections() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let output = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"]))
        let scheduler = WorkScheduler.shared
        let previous = scheduler.report().mode
        scheduler.configure(.normal)
        defer { scheduler.configure(previous) }
        var reports: [Layout] = []
        for height in [16, 32, 64] {
            let scenario = try await PreviewWorkflowScenario(height: height)
            defer { scenario.finish() }
            let source = try Data(contentsOf: scenario.fixture.file)
            let sheet = try await scenario.build()
            scenario.verify(sheet)
            for panelHeight: CGFloat in [480, 900] {
                reports.append(try await measure(scenario, sheet: sheet, panelHeight: panelHeight))
            }
            XCTAssertEqual(try Data(contentsOf: scenario.fixture.file), source)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let document = try encoder.encode(reports)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try document.write(to: output.appendingPathComponent("six-sides-zoom.json"), options: .atomic)
    }

    private func measure(_ scenario: PreviewWorkflowScenario, sheet: ProjectionSheet, panelHeight: CGFloat) async throws -> Layout {
        let projections = scenario.projections
        let images = projections.images
        let bounds = CGRect(x: 0, y: 0, width: Appearance.panelWidth, height: panelHeight)
        let host = NSHostingView(rootView: IsolateProjectionPanel(projections: projections, height: panelHeight))
        host.frame = bounds
        host.appearance = NSAppearance(named: .aqua)
        await waitForLayout(host, when: { self.canvases(in: host).filter { !$0.bounds.isEmpty && $0.image != nil }.count == 6 })
        await projections.waitUntilIdle()
        let canvases = canvases(in: host)
        XCTAssertEqual(canvases.count, 6)
        XCTAssertNil(host.window)
        XCTAssertEqual(projections.sheet?.id, sheet.id)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let fit = try pixels(bitmap)
        let readyJobs = projectionJobs()
        let cacheCount = projections.cachedSheetCount
        let cacheBytes = projections.cachedSheetBytes
        let reset = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "0", charactersIgnoringModifiers: "0", isARepeat: false, keyCode: 29))
        var samples: [Zoom] = []
        for index in sheet.views.indices {
            let projection = sheet.views[index]
            let side = projection.geometry.projection
            let canvas = try XCTUnwrap(canvases.first { $0.projection?.geometry.projection == side }, side.title)
            XCTAssertTrue(canvas.image === images[index])
            XCTAssertEqual(canvas.viewport, ProjectionViewport())
            XCTAssertEqual(canvas.accessibilityValue() as? String, "Zoom 100 percent")
            let dimensions = SIMD2(projection.pixelWidth, projection.pixelHeight)
            let view = SIMD2<Double>(Double(canvas.bounds.width), Double(canvas.bounds.height))
            let initial = canvas.viewport.imageRect(image: dimensions, in: view)
            let ratio = initial.size / view
            let offset = ratio.x >= ratio.y ? SIMD2(initial.size.x / 8, 0) : SIMD2(0, initial.size.y / 8)
            let anchor = view / 2 + offset
            let wheel = SixSidesWheel()
            wheel.point = canvas.convert(CGPoint(x: anchor.x, y: anchor.y), to: nil)
            let expected = pow(1.12, Double(wheel.scrollingDeltaY))
            let expectedValue = "Zoom \(Int((expected * 100).rounded())) percent"
            let start = ProcessInfo.processInfo.systemUptime
            canvas.scrollWheel(with: wheel)
            let handled = ProcessInfo.processInfo.systemUptime
            await waitForLayout(host, when: { canvas.accessibilityValue() as? String == expectedValue })
            let bound = ProcessInfo.processInfo.systemUptime
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let rendered = ProcessInfo.processInfo.systemUptime
            let zoomedPixels = try pixels(bitmap)
            XCTAssertNotEqual(zoomedPixels, fit)
            XCTAssertEqual(canvas.viewport.zoom, expected, accuracy: 1e-12)
            let zoomed = canvas.viewport.imageRect(image: dimensions, in: view)
            let before = (anchor - initial.origin) / initial.size
            let after = (anchor - zoomed.origin) / zoomed.size
            XCTAssertEqual(before.x, after.x, accuracy: 1e-9)
            XCTAssertEqual(before.y, after.y, accuracy: 1e-9)
            XCTAssertTrue(canvases.filter { $0 !== canvas }.allSatisfy { $0.viewport == ProjectionViewport() })
            samples.append(
                Zoom(
                    side: side.title, paneWidth: canvas.bounds.width, paneHeight: canvas.bounds.height, scale: canvas.viewport.zoom,
                    eventMilliseconds: (handled - start) * 1000, bindingMilliseconds: (bound - start) * 1000,
                    bitmapMilliseconds: (rendered - start) * 1000, pixelsSHA256: zoomedPixels))
            canvas.keyDown(with: reset)
            await waitForLayout(host, when: { canvas.accessibilityValue() as? String == "Zoom 100 percent" })
            host.cacheDisplay(in: host.bounds, to: bitmap)
            XCTAssertEqual(try pixels(bitmap), fit)
        }
        await projections.waitUntilIdle()
        let jobs = projectionJobs() - readyJobs
        XCTAssertEqual(jobs, 0)
        XCTAssertFalse(projections.running)
        XCTAssertEqual(projections.sheet?.id, sheet.id)
        XCTAssertEqual(projections.cachedSheetCount, cacheCount)
        XCTAssertEqual(projections.cachedSheetBytes, cacheBytes)
        XCTAssertTrue(zip(projections.images, images).allSatisfy { pair in pair.0 === pair.1 })
        XCTAssertEqual(projections.images.count, 6)
        XCTAssertEqual(samples.count, 6)
        return Layout(
            cells: scenario.value.indices.count, panelHeight: Int(panelHeight), panelWidth: Int(bounds.width), fitPixelsSHA256: fit,
            projectionJobs: jobs, firstZooms: samples)
    }

    private func canvases(in view: NSView) -> [IsolateProjectionCanvas] {
        if let canvas = view as? IsolateProjectionCanvas { return [canvas] }
        return view.subviews.flatMap { canvases(in: $0) }
    }

    private func projectionJobs() -> Int { WorkScheduler.shared.report().categories.first { $0.name == "Selection projections" }?.accepted ?? 0 }

    private func pixels(_ bitmap: NSBitmapImageRep) throws -> String {
        let start = try XCTUnwrap(bitmap.bitmapData)
        let data = Data(bytes: start, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private final class SixSidesWheel: NSEvent, @unchecked Sendable {
    var point = CGPoint.zero
    override var type: NSEvent.EventType { .scrollWheel }
    override var locationInWindow: NSPoint { point }
    override var scrollingDeltaY: CGFloat { 8 }
    override var hasPreciseScrollingDeltas: Bool { false }
}
