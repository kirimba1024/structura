import Analysis
import AppKit
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class IsolateCameraTests: XCTestCase {
    func testNativeOrbitKeepsStaticIsolateInteractiveAndScrollAndFocusDoNotEditEitherDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        source.select(.init(.init(x: 8, y: 0, z: 2), .init(x: 10, y: 2, z: 4)))
        let sourcePose = parent.cameraPresentation
        let sourceHistory = await source.document.history()
        let bytes = try Data(contentsOf: fixture.file)
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let session = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        let history = await editing.document.history()
        let revision = await editing.document.revision
        session.viewOptions.animatedTextures = false
        session.viewOptions.weatherMode = .clear
        session.viewOptions.clouds = false
        let viewport = MetalViewport(session: session)
        let window = OrbitInputWindow(contentRect: CGRect(x: 0, y: 0, width: 240, height: 180), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = viewport
        viewport.frame = CGRect(x: 0, y: 0, width: 240, height: 180)
        window.makeFirstResponder(viewport)
        defer {
            window.contentView = nil
            window.close()
        }
        for selected in [false, true] {
            if selected { editing.select(bounds) } else { editing.clear() }
            session.startSelecting()
            viewport.updateInput(modifiers: [])
            session.camera.position = center + SIMD3(4, 3, -6)
            let selectedBounds = editing.selection
            let original = session.camera.position
            let distance = simd_length(original - center)
            XCTAssertEqual(viewport.frameActivity, .onDemand)
            viewport.rightMouseDown(with: try mouse(.rightMouseDown, at: CGPoint(x: 100, y: 90), in: window))
            for tick in 1...12 {
                let event = try XCTUnwrap(
                    CGEvent(
                        mouseEventSource: nil, mouseType: .rightMouseDragged, mouseCursorPosition: CGPoint(x: CGFloat(120 + tick), y: 90), mouseButton: .right))
                event.setDoubleValueField(.mouseEventDeltaX, value: 2)
                event.setDoubleValueField(.mouseEventDeltaY, value: 0)
                let before = session.camera.position
                viewport.rightMouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: event)))
                XCTAssertTrue(session.lookMode)
                XCTAssertFalse(session.isFlying)
                XCTAssertEqual(viewport.frameActivity, .interactive)
                session.tick(at: Double(tick) / 10, delta: 0, fast: false)
                XCTAssertNotEqual(session.camera.position, before)
                XCTAssertEqual(simd_length(session.camera.position - center), distance, accuracy: 0.001)
                XCTAssertEqual(editing.selection, selectedBounds)
                XCTAssertNil(editing.preview)
            }
            viewport.rightMouseUp(with: try mouse(.rightMouseUp, at: CGPoint(x: 140, y: 90), in: window))
            XCTAssertEqual(viewport.frameActivity, .onDemand)
            let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
            viewport.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: scroll)))
            XCTAssertLessThan(simd_length(session.camera.position - center), distance)
        }
        viewport.rightMouseDown(with: try mouse(.rightMouseDown, at: CGPoint(x: 100, y: 90), in: window))
        let drag = try XCTUnwrap(
            CGEvent(mouseEventSource: nil, mouseType: .rightMouseDragged, mouseCursorPosition: CGPoint(x: 140, y: 90), mouseButton: .right))
        drag.setDoubleValueField(.mouseEventDeltaX, value: 20)
        let beforeFocusLoss = session.cameraPresentation
        viewport.rightMouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: drag)))
        window.makeFirstResponder(nil)
        viewport.updateInput(modifiers: [])
        session.tick(at: 2, delta: 0, fast: false)
        XCTAssertFalse(session.lookMode)
        XCTAssertEqual(viewport.frameActivity, .onDemand)
        XCTAssertEqual(session.cameraPresentation, beforeFocusLoss)
        let afterRevision = await editing.document.revision
        let afterHistory = await editing.document.history()
        let afterSourceHistory = await source.document.history()
        XCTAssertEqual(afterRevision, revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(afterSourceHistory, sourceHistory)
        XCTAssertEqual(parent.cameraPresentation, sourcePose)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await parent.shutdown()
    }

    func testRightDragKeepsTheReadyPinnedPasteThroughSearchAndCancel() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = await editing.document.snapshot().stateDigest
        session.setApplyImmediately(false)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        editing.select(BlockSelection(source, source))
        session.copySelection()
        await editing.waitForAction()
        session.pasteClipboard()
        editing.setPlacementCoordinate(.x, to: 8)
        await editing.previewWork.wait()
        let preview = try XCTUnwrap(editing.presentedPreview)
        let render = try XCTUnwrap(preview.render?.identity)
        let position = try XCTUnwrap(preview.proposal.placement?.origin)
        XCTAssertEqual(position.x, 8)
        XCTAssertTrue(editing.hasReadyPinnedPlacement)

        let viewport = MetalViewport(session: session)
        let window = OrbitInputWindow(contentRect: CGRect(x: 0, y: 0, width: 240, height: 180), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = viewport
        window.makeFirstResponder(viewport)
        defer {
            window.contentView = nil
            window.close()
        }
        viewport.updateInput(modifiers: [])
        let camera = session.cameraPresentation
        viewport.rightMouseDown(with: try mouse(.rightMouseDown, at: CGPoint(x: 100, y: 90), in: window))
        XCTAssertTrue(session.lookMode)
        let drag = try XCTUnwrap(
            CGEvent(mouseEventSource: nil, mouseType: .rightMouseDragged, mouseCursorPosition: CGPoint(x: 140, y: 90), mouseButton: .right))
        drag.setDoubleValueField(.mouseEventDeltaX, value: 20)
        viewport.rightMouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: drag)))
        viewport.rightMouseUp(with: try mouse(.rightMouseUp, at: CGPoint(x: 140, y: 90), in: window))
        XCTAssertNotEqual(session.cameraPresentation, camera)
        XCTAssertTrue(editing.hasReadyPinnedPlacement)
        session.openSearch()
        XCTAssertEqual(session.toolWorkspace, .search)
        session.closeTools()

        XCTAssertEqual(session.selectedPointerTool, .paint)
        XCTAssertTrue(editing.hasReadyPinnedPlacement)
        XCTAssertEqual(editing.previewGeneration, preview.generation)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, render)
        XCTAssertEqual(editing.preview?.placement?.origin, position)
        XCTAssertFalse(editing.previewWork.running)
        XCTAssertTrue(EditorCommand.apply.enabled(in: session))
        XCTAssertTrue(EditorCommand.cancel.enabled(in: session))
        EditorCommand.cancel.perform(in: session)
        await editing.waitForAction()
        let cancelled = await editing.document.snapshot().stateDigest
        XCTAssertEqual(cancelled, original)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testZoomKeepsTheFramedDetailAwayFromTheSelectionPanelInIsolate() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        source.select(fixture.value.selection(at: .zero))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let session = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        let roomCenter = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        let detail = BlockPosition(x: 29, y: 0, z: 4)
        let detailCenter = detail.vector + 0.5
        editing.select(BlockSelection(detail, detail))
        await editing.waitForSelection()
        let size = CGSize(width: 1040, height: 480)
        session.sceneViewportSize = size
        session.sceneOverlayFrames = ["overlay.selection.model": CGRect(x: 780, y: 8, width: 252, height: 130)]
        session.frameSelection()
        await session.waitForFraming()

        func projectedDetail() throws -> SIMD2<Float> {
            let view = CameraSnapshot(position: session.camera.position, forward: session.camera.forward, aspect: Float(size.width / size.height), inputAt: nil)
            return try XCTUnwrap(view.project(detailCenter))
        }
        let framedPoint = try projectedDetail()
        let framed = session.cameraPresentation
        let framedDistance = simd_length(framed.position - detailCenter)
        let original = await editing.document.snapshot().stateDigest
        XCTAssertLessThan(framedPoint.x, -0.1)
        let viewport = MetalViewport(session: session)
        let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        viewport.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: scroll)))
        let nearDistance = simd_length(session.camera.position - detailCenter)
        XCTAssertLessThan(nearDistance, framedDistance)
        let nearPoint = try projectedDetail()
        XCTAssertEqual(nearPoint.x, framedPoint.x, accuracy: 0.0001)
        XCTAssertEqual(nearPoint.y, framedPoint.y, accuracy: 0.0001)

        session.zoomStructure(factor: 1.25)
        XCTAssertGreaterThan(simd_length(session.camera.position - detailCenter), nearDistance)
        let farPoint = try projectedDetail()
        XCTAssertEqual(farPoint.x, framedPoint.x, accuracy: 0.0001)
        XCTAssertEqual(farPoint.y, framedPoint.y, accuracy: 0.0001)
        XCTAssertEqual(session.camera.yaw, framed.yaw)
        XCTAssertEqual(session.camera.pitch, framed.pitch)
        XCTAssertFalse(session.framing.running)

        editing.clear()
        let roomDistance = simd_length(session.camera.position - roomCenter)
        session.zoomStructure(factor: 1.25)
        XCTAssertEqual(simd_length(session.camera.position - roomCenter), roomDistance * 1.25, accuracy: 0.001)
        let after = await editing.document.snapshot().stateDigest
        XCTAssertEqual(after, original)
        await parent.shutdown()
    }

    func testNativeProjectionDragPansAnEnlargedImageAndWheelAndFitStillWork() throws {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let canvas = IsolateProjectionCanvas(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        canvas.image = try XCTUnwrap(context.makeImage())
        let window = NSWindow(contentRect: canvas.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer {
            window.contentView = nil
            window.close()
        }
        let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 8, wheel2: 0, wheel3: 0))
        scroll.location = CGPoint(x: 100, y: 100)
        var published: ProjectionViewport?
        canvas.changed = { published = $0 }
        canvas.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: scroll)))
        XCTAssertGreaterThan(canvas.viewport.zoom, 1)
        let zoomed = canvas.viewport
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 100, y: 100), in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 130, y: 100), in: window))
        let dragged = canvas.viewport
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 150, y: 100), in: window))
        XCTAssertNotEqual(dragged, zoomed)
        XCTAssertNotEqual(canvas.viewport, dragged)
        XCTAssertEqual(canvas.viewport.zoom, zoomed.zoom)
        XCTAssertEqual(published, canvas.viewport)

        canvas.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 130, y: 100), in: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 100, y: 100), in: window))
        let interrupted = canvas.viewport
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 80, y: 100), in: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 70, y: 100), in: window))
        XCTAssertEqual(canvas.viewport, interrupted)
        let reset = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 2, windowNumber: window.windowNumber, context: nil,
                characters: "0", charactersIgnoringModifiers: "0", isARepeat: false, keyCode: 29))
        canvas.keyDown(with: reset)
        XCTAssertEqual(canvas.viewport, ProjectionViewport())
    }

    func testReleasedResizeHandleDoesNotConsumeTheNextOrbitPress() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selection = BlockSelection(.init(x: 8, y: 0, z: 2), .init(x: 10, y: 2, z: 4))
        editing.select(selection)
        editing.isolation = selection
        session.input.prefersLook = false
        session.camera.position = SIMD3(20, 12, -10)
        session.camera.yaw = 135
        session.camera.pitch = 30
        let viewport = MetalViewport(session: session)
        let window = OrbitInputWindow(contentRect: CGRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = viewport
        window.makeFirstResponder(viewport)
        defer {
            window.contentView = nil
            window.close()
        }
        viewport.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        viewport.layout()
        viewport.updateInput(modifiers: [])
        let center = (selection.lower.vector + selection.upper.vector + 1) / 2
        viewport.updateGizmo(
            camera: CameraSnapshot(
                position: session.camera.position, forward: simd_normalize(SIMD3<Float>(center - session.camera.position)), aspect: 1.6, inputAt: nil))
        let handle = try XCTUnwrap(viewport.selectionHandles.handles.first)
        let windowPoint = viewport.selectionHandles.convert(handle.point, to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: windowPoint, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1,
                    pressure: 0))
        }
        viewport.selectionHandles.mouseDown(with: try event(.leftMouseDown))
        XCTAssertTrue(viewport.selectionHandles.isDragging)
        viewport.rightMouseDown(with: try event(.rightMouseDown))
        XCTAssertFalse(viewport.selectionHandles.isDragging)
        XCTAssertFalse(session.input.rightButtonHeld)
        viewport.selectionHandles.mouseDown(with: try event(.leftMouseDown))
        viewport.selectionHandles.mouseUp(with: try event(.leftMouseUp))
        XCTAssertNotNil(viewport.selectionHandles.active)
        XCTAssertFalse(viewport.selectionHandles.isDragging)
        viewport.rightMouseDown(with: try event(.rightMouseDown))
        XCTAssertNil(viewport.selectionHandles.active)
        let distance = simd_length(session.camera.position - center)
        let position = session.camera.position
        let drag = try XCTUnwrap(
            CGEvent(
                mouseEventSource: nil, mouseType: .rightMouseDragged,
                mouseCursorPosition: CGPoint(x: windowPoint.x + 10, y: windowPoint.y + 10), mouseButton: .right))
        drag.setDoubleValueField(.mouseEventDeltaX, value: 30)
        drag.setDoubleValueField(.mouseEventDeltaY, value: 10)
        viewport.rightMouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: drag)))
        XCTAssertTrue(session.input.rightButtonHeld)
        session.tick(at: 2, delta: 0, fast: false)
        XCTAssertNotEqual(session.camera.position, position)
        XCTAssertEqual(simd_length(session.camera.position - center), distance, accuracy: 0.001)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertNil(editing.preview)
        viewport.rightMouseUp(with: try event(.rightMouseUp))
        await session.shutdown()
    }

    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0))
    }
}

@MainActor private final class OrbitInputWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
