import AppKit
import Editing
import Meshing
import PixelUI
import Rendering
import SwiftUI
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class TerrainWorkspaceTests: XCTestCase {
    func testStampHoverUsesTheSceneFrameAndStopsAtOverlayControls() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let mouse = TerrainViewportFixture(session: session)
        defer { mouse.close() }
        mouse.aim(at: SIMD3(8.5, 0, 3.5))
        editing.retainClipboard(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:dirt", properties: [:])], indices: [0], objects: []))
        editing.paste(stamping: true)
        mouse.viewport.updateInput()
        mouse.viewport.mouseMoved(with: try mouse.event(.mouseMoved))
        await editing.placement.waitForTracking()
        XCTAssertNil(editing.placement.hint)

        let point = CGPoint(x: 100, y: 100)
        mouse.viewport.updateHover(at: point)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.placement.hint?.extent.lower.x, 8)
        let overlay = NSView(frame: CGRect(x: 80, y: 80, width: 40, height: 40))
        mouse.viewport.addSubview(overlay)
        mouse.viewport.updateHover(at: point)
        mouse.viewport.mouseMoved(with: try mouse.event(.mouseMoved))
        await editing.placement.waitForTracking()
        XCTAssertNil(editing.placement.hint)
        XCTAssertTrue(editing.isStamping)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testTerrainHoverUsesTheViewportRayAndDrawsTheChosenFootprintWithoutASelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.clear()
        session.choosePointerTool(.terrain)
        XCTAssertEqual(session.editorMode, .terrain)
        XCTAssertNil(editing.selection)
        let renderer = try XCTUnwrap(session.renderer)
        let materials = try XCTUnwrap(editing.exportMaterials)
        let loaded = try await editing.document.column(.init(x: 0, z: 0))
        let column = try XCTUnwrap(loaded)
        _ = await renderer.retain([column.address], revision: 1)
        _ = try await renderer.install([TerrainMesher.build(column, neighbors: [:], materials: materials)], documentRevision: 1)
        let texture = try SceneCapture.texture(in: session, width: 256, height: 256)
        let camera = CameraSnapshot(position: SIMD3(8.5, 9, 9), forward: simd_normalize(SIMD3(0, -1, -1)), aspect: 1, inputAt: nil)
        session.camera.position = SIMD3(8.5, 5, 3.5)
        session.camera.yaw = 0
        session.camera.pitch = 90
        let mouse = TerrainViewportFixture(session: session)
        defer { mouse.close() }
        var counts: [Int] = []
        for radius in [0, 2] {
            editing.brushModel.brushRadius = radius
            editing.brushModel.terrainShape = .disk
            XCTAssertTrue(session.cursorMode)
            XCTAssertTrue(session.canBrushScene)
            XCTAssertTrue(mouse.window.isKeyWindow)
            mouse.viewport.updateHover(at: NSPoint(x: 100, y: 100))
            await session.inspection.waitUntilIdle()
            XCTAssertEqual(session.inspection.block, .init(x: 8, y: 0, z: 3), session.inspection.label)
            XCTAssertEqual(editing.brushHoverPoint, .init(x: 8, y: 0, z: 3))
            var frame = mouse.viewport.sceneFrame(texture: texture, camera: camera)
            let brush = try XCTUnwrap(frame.brush)
            XCTAssertEqual(brush.center, .init(x: 8, y: 0, z: 3))
            XCTAssertEqual(brush.settings.radius, radius)
            XCTAssertEqual(brush.settings.shape, .disk)
            XCTAssertNil(frame.selection)
            XCTAssertNil(editing.preview)
            await renderer.prepareBrush(brush.settings)
            frame.view.clouds = false
            frame.view.distanceFog = false
            frame.view.fluidFog = false
            frame.view.animatedTextures = false
            frame.time = 0
            frame.bounds = nil
            frame.guides = nil
            frame.hover = nil
            let visible = try await SceneCapture.pixels(frame, in: session)
            frame.brush = nil
            let base = try await SceneCapture.pixels(frame, in: session)
            let changed = stride(from: 0, to: visible.count, by: 4).filter { Array(visible[$0..<$0 + 4]) != Array(base[$0..<$0 + 4]) }
            XCTAssertGreaterThan(changed.count, 20, "The actual terrain footprint must draw over the ground")
            counts.append(changed.count)
        }
        XCTAssertGreaterThan(counts[1], counts[0] * 2, "Radius two must visibly cover more ground than the single-column brush")
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testTerrainMouseStrokePreviewsBeforeApplyAndKeepsOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.clear()
        session.choosePointerTool(.terrain)
        editing.brushModel.brushRadius = 2
        editing.brushModel.terrainShape = .disk
        editing.brushModel.terrainAmount = 2
        editing.setApplyImmediately(false)
        let mouse = TerrainViewportFixture(session: session)
        defer { mouse.close() }
        mouse.aim(at: SIMD3(8.5, 1, 3.5))
        mouse.viewport.mouseDown(with: try mouse.event(.leftMouseDown))
        mouse.viewport.mouseUp(with: try mouse.event(.leftMouseUp))
        await editing.waitForStroke()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        XCTAssertNotNil(editing.presentedPreview?.render)
        XCTAssertNil(editing.selection)
        let beforeHistory = await editing.document.history()
        XCTAssertTrue(beforeHistory.entries.isEmpty)
        let before = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(before?.sections[0]?.state(8, 2, 3), .air)
        editing.apply()
        await editing.waitForAction()
        let raised = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(raised?.sections[0]?.state(8, 2, 3).name, "minecraft:stone")
        XCTAssertEqual(raised?.sections[0]?.state(10, 2, 3).name, "minecraft:stone")
        XCTAssertEqual(raised?.sections[0]?.state(10, 2, 5), .air)
        let appliedHistory = await editing.document.history()
        XCTAssertEqual(appliedHistory.entries.count, 1)
        XCTAssertEqual(appliedHistory.entries.first?.label, "Raise terrain")
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.sections[0]?.state(8, 2, 3), .air)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testTerrainControlsKeepOperationsShapesAndTypedSteppersCompact() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        fixture.session.choosePointerTool(.terrain)
        for operation in [TerrainOperation.raise, .level] {
            editing.brushModel.terrainOperation = operation
            let host = NSHostingView(
                rootView: TerrainBrushPanel(editing: editing).padding(8).frame(width: 320, height: 200, alignment: .topLeading).hoverHints())
            host.frame = NSRect(x: 0, y: 0, width: 320, height: 200)
            let valueTitle = operation == .level ? "Target height · Y" : "Height change"
            await waitForLayout(
                host,
                when: {
                    self.targets(host).contains { $0.accessibilityHelp()?.hasPrefix(valueTitle + "\n") == true }
                })
            let hints = targets(host)
            let modes = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Terrain operation\n") == true })
            let shape = editing.brushModel.terrainShape == .disk ? "Round" : "Square"
            let footprint = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Brush footprint · " + shape) == true })
            for target in [modes, footprint] {
                XCTAssertEqual(target.bounds.height, Appearance.controlHeight)
                let rect = target.convert(target.bounds, to: host)
                XCTAssertGreaterThanOrEqual(rect.minX, 8)
                XCTAssertLessThanOrEqual(rect.maxX, 312)
            }
            let controls = descendants(host)
            let operations = ["Raise", "Lower", "Level", "Smooth"]
            let segments = try XCTUnwrap(controls.compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == operations.count })
            XCTAssertEqual((0..<segments.segmentCount).compactMap { segments.label(forSegment: $0) }, operations)
            XCTAssertEqual(segments.selectedSegment, try XCTUnwrap(operations.firstIndex(of: operation.rawValue)))
            let fields = controls.compactMap { $0 as? NSTextField }
            let steppers = controls.compactMap { $0 as? NSStepper }
            XCTAssertEqual(fields.count, 2)
            XCTAssertEqual(steppers.count, 2)
            for name in ["Brush size", valueTitle] {
                let numericHints = hints.filter { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true }
                let frames = numericHints.map { $0.convert($0.bounds, to: host) }
                XCTAssertEqual(frames.count, 2, name)
                for frame in frames {
                    XCTAssertGreaterThan(frame.height, 0, name)
                    XCTAssertLessThanOrEqual(frame.height, Appearance.controlHeight, name)
                    XCTAssertGreaterThanOrEqual(frame.minX, 8, name)
                    XCTAssertLessThanOrEqual(frame.maxX, 312, name)
                }
            }
            for field in fields {
                XCTAssertFalse(field.isHidden)
                XCTAssertTrue(field.isEditable)
            }
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("terrain-" + operation.rawValue + ".png"))
            }
        }
        await fixture.session.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func targets(_ view: NSView) -> [HoverHintTarget] { descendants(view).compactMap { $0 as? HoverHintTarget } }
}

@MainActor private final class TerrainViewportFixture {
    let session: DocumentSession
    let window: NSWindow
    let viewport: MetalViewport

    init(session: DocumentSession) {
        self.session = session
        window = TerrainTestWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        viewport = MetalViewport(session: session)
        window.contentView = viewport
        viewport.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        window.makeFirstResponder(viewport)
        session.startSelecting()
    }

    func aim(at point: SIMD3<Double>) {
        session.camera.position = point + SIMD3(0, 4, 0)
        session.camera.yaw = 0
        session.camera.pitch = 90
    }

    func event(_ type: NSEvent.EventType) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 100, y: 100), modifierFlags: [], timestamp: 1,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}

@MainActor private final class TerrainTestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: 100, y: 100) }
}
