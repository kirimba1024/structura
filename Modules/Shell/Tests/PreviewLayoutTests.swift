import Analysis
import AppKit
import Document
import Editing
import Formats
import Meshing
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PreviewLayoutTests: XCTestCase {
    func testSelectKeepsOneIdentityAndLocalActionsAboveTheModelWithRoomToDrag() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let name = "Archivist of the very distant northern village"
        var nodes = try XCTUnwrap(fixture.value.entities)
        guard case .compound(var fields) = nodes[0] else { return XCTFail("Entity compound") }
        fields["CustomName"] = .string("{\"text\":\"" + name + "\"}")
        nodes[0] = .compound(fields)
        let value = fixture.value
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: value.indices, objects: value.objects, entities: nodes),
            to: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let art = try await NativeCommandTestImages.load().images
        let entity = try XCTUnwrap(try WorldEntity.read(.list(type: 10, nodes)).first)
        let bytes = try Data(contentsOf: fixture.file)
        session.choosePointerTool(.select)
        editing.select(entity)
        await editing.waitForSelection()
        editing.projections.shown = true
        editing.projections.mode = .model
        await editing.projections.waitUntilIdle()
        XCTAssertNotNil(editing.projections.model)
        for height in [420.0, 700] {
            let host = NSHostingView(
                rootView: WorkspaceInspector(session: session, editing: editing, height: height, showsDocumentContext: false)
                    .environment(\.workspaceToolRailActive, true).environment(\.actionIconImages, art)
                    .font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: 320, height: height)
            let window = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            await waitForLayout(host, when: { self.descendants(host).contains { $0 is SelectionModelCanvas } })
            let views = descendants(host)
            let canvas = try XCTUnwrap(views.compactMap { $0 as? SelectionModelCanvas }.first)
            let captions = views.compactMap { $0 as? InstanceIdentityControl }
            XCTAssertEqual(captions.count, 1)
            let caption = try XCTUnwrap(captions.first)
            let reset = try hint("Reset view", in: host)
            XCTAssertEqual(caption.accessibilityLabel(), ObjectNames.label(entity))
            XCTAssertTrue(caption.accessibilityHelp()?.contains("Source: Structure · source.nbt") == true)
            let a = caption.convert(caption.bounds, to: host)
            let b = reset.convert(reset.bounds, to: host)
            let model = canvas.convert(canvas.bounds, to: host)
            for rectangle in [a, b, model] { XCTAssertTrue(host.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rectangle), "\(rectangle) within \(host.bounds)") }
            XCTAssertGreaterThanOrEqual(a.height, 42)
            XCTAssertLessThanOrEqual(a.maxX, b.minX + 1)
            XCTAssertGreaterThanOrEqual(b.minY, a.minY - 1)
            XCTAssertLessThanOrEqual(b.maxY, a.maxY + 1)
            XCTAssertLessThanOrEqual(a.maxY, model.minY + 1)
            XCTAssertGreaterThanOrEqual(model.height, 120)
            XCTAssertGreaterThan(model.width, 240)
            let modelHit = host.hitTest(host.convert(CGPoint(x: model.midX, y: model.midY), to: host.superview))
            XCTAssertTrue(modelHit === canvas || modelHit?.isDescendant(of: canvas) == true)
            let buttonHit = host.hitTest(host.convert(CGPoint(x: b.midX, y: b.midY), to: host.superview))
            XCTAssertNotNil(buttonHit)
            XCTAssertFalse(buttonHit is InstanceIdentityControl)
            XCTAssertFalse(buttonHit is SelectionModelCanvas)
            try save(host, name: "select-preview-\(Int(height))")
            if height == 700 {
                editing.projections.modelFailed(WorldError.invalid("Preview upload failed"), revision: editing.projections.modelRevision)
                await waitForLayout(
                    host, when: { self.descendants(host).contains { $0.accessibilityHelp()?.hasPrefix("Unable to display the selection model") == true } })
                XCTAssertNotNil(editing.projections.failure)
                let failure = try hint("Unable to display the selection model", in: host)
                XCTAssertTrue(host.bounds.contains(failure.convert(failure.bounds, to: host)))
                try save(host, name: "select-preview-error")
                editing.clear()
                await editing.waitForSelection()
                await waitForLayout(host, when: { !self.descendants(host).contains { $0 is SelectionModelCanvas } })
                XCTAssertTrue(descendants(host).compactMap { $0 as? SelectionModelCanvas }.isEmpty)
                try save(host, name: "select-preview-empty")
            }
            window.contentView = nil
            window.close()
        }
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testIsolatePreviewStaysFullyVisibleInTheRealMinimumWorkspace() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        source.select(try XCTUnwrap(try WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first))
        await source.waitForSelection()
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let room = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        XCTAssertTrue(room.isIsolatedWorkspace)
        editing.projections.shown = true
        editing.projections.mode = .model
        await editing.projections.waitUntilIdle()
        let art = try await NativeCommandTestImages.load().images
        let host = NSHostingView(
            rootView: WorkspaceView(session: room).environment(\.actionIconImages, art)
                .font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 1040, height: 480)
        let window = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        await waitForLayout(host)
        if !room.toolControlsShown { room.toggleToolControls() }
        await waitForLayout(host, when: { self.descendants(host).contains { $0 is SelectionModelCanvas } })
        let views = descendants(host)
        let canvas = try XCTUnwrap(views.compactMap { $0 as? SelectionModelCanvas }.first)
        let caption = try XCTUnwrap(views.compactMap { $0 as? InstanceIdentityControl }.first)
        let reset = try hint("Reset view", in: host)
        XCTAssertGreaterThanOrEqual(canvas.bounds.height, 104)
        for view in [canvas, caption, reset] {
            let rectangle = view.convert(view.bounds, to: host)
            XCTAssertTrue(host.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rectangle), "\(type(of: view)): \(rectangle)")
            XCTAssertGreaterThanOrEqual(view.visibleRect.width, view.bounds.width - 1)
            XCTAssertGreaterThanOrEqual(view.visibleRect.height, view.bounds.height - 1)
        }
        try save(host, name: "select-preview-isolate-1040x480")
        await parent.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func hint(_ title: String, in host: NSView) throws -> NSView {
        try XCTUnwrap(descendants(host).first { $0.accessibilityHelp()?.hasPrefix(title) == true }, title)
    }
    private func save(_ view: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent(name + "-\(scale)x.png"))
        }
    }
}
