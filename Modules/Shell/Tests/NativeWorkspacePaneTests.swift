import AppKit
import Assets
import Editing
import Maps
import Meshing
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NativeWorkspacePaneTests: XCTestCase {
    func testResizingAndHideRestoreUseTheActualViewportWithoutChangingTheDocumentOrCamera() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.zero, .init(x: 7, y: 2, z: 7)))
        await editing.waitForSelection()
        let host = NSHostingView(rootView: WorkspaceView(session: session))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        await settle(host)
        window.setContentSize(CGSize(width: 1040, height: 600))
        await settle(host)
        let split = try XCTUnwrap(descendants(host).compactMap { $0 as? NSSplitView }.first)
        let controller = try XCTUnwrap(split.delegate as? WorkspaceSplitController)
        let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first)
        XCTAssertEqual(controller.panelHost.view.bounds.width, 320, accuracy: 0.5)
        XCTAssertEqual(viewport.bounds.width + controller.panelHost.view.bounds.width + split.dividerThickness, 1040, accuracy: 0.5)
        XCTAssertEqual(session.sceneViewportSize, viewport.bounds.size)
        let camera = session.cameraPresentation
        let selection = editing.selection
        let revision = await editing.document.revision
        let source = try Data(contentsOf: fixture.file)
        for width in [CGFloat(240), 320, 480] {
            split.setPosition(split.bounds.width - width - split.dividerThickness, ofDividerAt: 0)
            await settle(host)
            XCTAssertEqual(controller.panelHost.view.bounds.width, width, accuracy: 0.5)
            XCTAssertEqual(session.preferences.sidebarWidth, width, accuracy: 0.5)
            XCTAssertEqual(viewport.bounds.width + width + split.dividerThickness, 1040, accuracy: 0.5)
            XCTAssertEqual(session.sceneViewportSize, viewport.bounds.size)
            XCTAssertEqual(session.cameraPresentation, camera)
            XCTAssertEqual(editing.selection, selection)
            let texture = try SceneCapture.texture(in: session, width: Int(viewport.bounds.width), height: Int(viewport.bounds.height))
            let snapshot = CameraSnapshot(
                position: session.camera.position, forward: session.camera.forward, aspect: Float(viewport.bounds.width / viewport.bounds.height), inputAt: nil)
            let frame = viewport.sceneFrame(texture: texture, camera: snapshot)
            XCTAssertEqual(frame.visibleArea, SIMD4<Int>(0, 0, texture.width, texture.height))
            try await capturePanel(controller.panelHost.view, session: session, name: "world-1040-pane-\(Int(width))")
        }
        window.setContentSize(CGSize(width: 1440, height: 900))
        await settle(host)
        XCTAssertEqual(controller.panelHost.view.bounds.width, 480, accuracy: 0.5)
        try await capturePanel(controller.panelHost.view, session: session, name: "world-1440-pane-480")
        window.setContentSize(CGSize(width: 1040, height: 480))
        await settle(host)
        XCTAssertEqual(viewport.bounds.height, 480, accuracy: 0.5)
        session.toggleSidePanels()
        await settle(host)
        XCTAssertTrue(controller.panelItem.isCollapsed)
        XCTAssertEqual(viewport.bounds.width, 1040, accuracy: 0.5)
        session.toggleSidePanels()
        await settle(host)
        XCTAssertFalse(controller.panelItem.isCollapsed)
        XCTAssertEqual(controller.panelHost.view.bounds.width, 480, accuracy: 0.5)
        XCTAssertEqual(session.cameraPresentation, camera)
        XCTAssertEqual(editing.selection, selection)
        let finalRevision = await editing.document.revision
        XCTAssertEqual(finalRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testWindowCoordinatePickingTracksTheViewportAfterNativeDividerResizes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.startSelecting()
        let host = NSHostingView(rootView: WorkspaceView(session: session))
        host.sizingOptions = []
        let window = PaneInputWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1040, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        await settle(host)
        window.setContentSize(CGSize(width: 1040, height: 600))
        await settle(host)
        let split = try XCTUnwrap(descendants(host).compactMap { $0 as? NSSplitView }.first)
        let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first)
        session.camera.position = SIMD3(12.5, 12, 4.5)
        session.camera.yaw = 0
        session.camera.pitch = 90
        let expected = BlockPosition(x: 14, y: 0, z: 4)
        let source = try Data(contentsOf: fixture.file)
        for width in [CGFloat(240), 420, 480] {
            session.clearSelection()
            split.setPosition(split.bounds.width - width - split.dividerThickness, ofDividerAt: 0)
            await settle(host)
            let snapshot = CameraSnapshot(
                position: session.camera.position, forward: session.camera.forward, aspect: Float(viewport.bounds.width / viewport.bounds.height), inputAt: nil)
            let point = try XCTUnwrap(snapshot.project(SIMD3(14.5, 0.5, 4.5)))
            let local = CGPoint(x: (CGFloat(point.x) + 1) * viewport.bounds.width / 2, y: (CGFloat(point.y) + 1) * viewport.bounds.height / 2)
            let location = viewport.convert(local, to: nil)
            let hostPoint = host.convert(location, from: nil)
            let receiver = try XCTUnwrap(host.hitTest(host.convert(hostPoint, to: host.superview)))
            XCTAssertTrue(receiver === viewport)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
                if type == .leftMouseDown { receiver.mouseDown(with: event) } else { receiver.mouseUp(with: event) }
            }
            await editing.waitForSelection()
            XCTAssertEqual(editing.selection, BlockSelection(expected, expected))
            XCTAssertFalse(editing.hasUnsavedChanges)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testFullMapAndIsolateRestoreTheSamePanelWidthAndKeepTheSources() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let source = try Data(contentsOf: fixture.file)
        let host = NSHostingView(rootView: WorkshopContainer(session: session))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        await settle(host)
        window.setContentSize(CGSize(width: 1040, height: 600))
        await settle(host)
        var split = try XCTUnwrap(descendants(host).compactMap { $0 as? NSSplitView }.first)
        var controller = try XCTUnwrap(split.delegate as? WorkspaceSplitController)
        split.setPosition(split.bounds.width - 420 - split.dividerThickness, ofDividerAt: 0)
        await settle(host)
        XCTAssertEqual(session.preferences.sidebarWidth, 420, accuracy: 0.5)
        session.toggleMap()
        await settle(host)
        XCTAssertTrue(session.maps.shown)
        XCTAssertTrue(controller.panelItem.isCollapsed)
        session.toggleMap()
        await settle(host)
        XCTAssertFalse(controller.panelItem.isCollapsed)
        XCTAssertEqual(controller.panelHost.view.bounds.width, 420, accuracy: 0.5)
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.zero, .init(x: 7, y: 2, z: 7)))
        await editing.waitForSelection()
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        await settle(host)
        split = try XCTUnwrap(descendants(host).compactMap { $0 as? NSSplitView }.first)
        controller = try XCTUnwrap(split.delegate as? WorkspaceSplitController)
        XCTAssertEqual(controller.panelHost.view.bounds.width, 420, accuracy: 0.5)
        XCTAssertFalse(descendants(controller.panelHost.view).contains { $0 is MapMetalView })
        window.setContentSize(CGSize(width: 1040, height: 480))
        await settle(host)
        XCTAssertEqual(controller.panelHost.view.bounds.height, 480, accuracy: 0.5)
        if ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] != nil {
            for width in [CGFloat(240), 320, 480] {
                split.setPosition(split.bounds.width - width - split.dividerThickness, ofDividerAt: 0)
                await settle(host)
                try await capturePanel(controller.panelHost.view, session: child, name: "isolate-1040x480-pane-\(Int(width))")
            }
            window.setContentSize(CGSize(width: 1440, height: 900))
            await settle(host)
            try await capturePanel(controller.panelHost.view, session: child, name: "isolate-1440-pane-480")
            split.setPosition(split.bounds.width - 420 - split.dividerThickness, ofDividerAt: 0)
            await settle(host)
        }
        child.showWorld()
        await settle(host)
        split = try XCTUnwrap(descendants(host).compactMap { $0 as? NSSplitView }.first)
        controller = try XCTUnwrap(split.delegate as? WorkspaceSplitController)
        XCTAssertEqual(controller.panelHost.view.bounds.width, 420, accuracy: 0.5)
        XCTAssertTrue(session.editing === editing)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    private func settle(_ host: NSView) async {
        for _ in 0..<15 {
            host.window?.contentView?.superview?.layoutSubtreeIfNeeded()
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func capturePanel(_ panel: NSView, session: DocumentSession, name: String) async throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        await session.maps.waitUntilIdle()
        await session.editing?.projections.waitUntilIdle()
        await settle(panel)
        var overlays: [NSView] = []
        defer { for overlay in overlays { overlay.removeFromSuperview() } }
        let renderer = try MapMetalRenderer(device: XCTUnwrap(session.device))
        for map in descendants(panel).compactMap({ $0 as? MapMetalView }) {
            await map.waitUntilIdle()
            guard let frame = map.displayedFrame else { continue }
            let region = session.maps.miniRegion(
                at: session.camera.position, projection: MapPresentation(frame).projection, size: map.bounds.size, frame: frame)
            let raster = try renderer.snapshot(frame: frame, region: region, width: Int(map.bounds.width) * 2, height: Int(map.bounds.height) * 2)
            let image = try XCTUnwrap(PixelImage.rgba(Data(raster.pixels), width: raster.width, height: raster.height))
            let overlay = NSImageView(frame: map.bounds)
            overlay.image = NSImage(cgImage: image, size: map.bounds.size)
            overlay.imageScaling = .scaleAxesIndependently
            overlay.wantsLayer = true
            overlay.layer?.zPosition = 1
            map.addSubview(overlay)
            overlays.append(overlay)
        }
        try autoreleasepool {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(panel.bounds.width) * 2, pixelsHigh: Int(panel.bounds.height) * 2,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = panel.bounds.size
            panel.cacheDisplay(in: panel.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}

@MainActor private final class PaneInputWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
