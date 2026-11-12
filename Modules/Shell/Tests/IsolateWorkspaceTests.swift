import AppKit
import Assets
import Editing
import Formats
import Meshing
import Rendering
import SwiftUI
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class IsolateWorkspaceTests: XCTestCase {
    func testWorkshopChangesTheNativeViewportOwnerWhenEnteringAndLeavingIsolation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let host = NSHostingView(rootView: WorkshopContainer(session: root).frame(width: 1040, height: 480))
        host.frame = CGRect(x: 0, y: 0, width: 1040, height: 480)
        func viewport(_ view: NSView) -> MetalViewport? {
            if let viewport = view as? MetalViewport { return viewport }
            return view.subviews.lazy.compactMap(viewport).first
        }
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(try XCTUnwrap(viewport(host)).session === root)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 0, z: 2)))
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        for _ in 0..<5 {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(try XCTUnwrap(viewport(host)).session === child)
        child.showWorld()
        for _ in 0..<5 {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(try XCTUnwrap(viewport(host)).session === root)
        await root.shutdown()
    }

    func testIsolatedEntityOrbitsAndBuildsBesideItsSourceWithOneUndo() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton")
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        original.select(entity)
        await original.waitForSelection()
        let sourceHistory = await original.document.history()
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let session = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        XCTAssertFalse(editing.document === original.document)
        XCTAssertEqual(session.editorMode, .isolate)
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(editing.isolatedTerrain?.hasAnimatedEntities == true)
        let source = try XCTUnwrap(editing.isolation)
        let center = (source.lower.vector + source.upper.vector + 1) / 2
        session.camera.position = center + SIMD3(4, 3, -6)
        session.camera.yaw = 0
        session.camera.pitch = 20
        let viewport = MetalViewport(session: session)
        let window = IsolateInputWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = viewport
        window.makeFirstResponder(viewport)
        defer {
            window.contentView = nil
            window.close()
        }
        viewport.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let down = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: CGPoint(x: 100, y: 100), modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0))
        viewport.rightMouseDown(with: down)
        let previous = session.camera.position
        let distance = simd_length(previous - center)
        let event = try XCTUnwrap(
            CGEvent(mouseEventSource: nil, mouseType: .rightMouseDragged, mouseCursorPosition: CGPoint(x: 100, y: 100), mouseButton: .right))
        event.setDoubleValueField(.mouseEventDeltaX, value: 20)
        event.setDoubleValueField(.mouseEventDeltaY, value: 7)
        viewport.rightMouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        session.flushCameraTurn()
        XCTAssertNotEqual(session.camera.position, previous)
        XCTAssertEqual(simd_length(session.camera.position - center), distance, accuracy: 0.001)
        viewport.rightMouseUp(with: down)
        session.chooseIsolateTool(.paint)
        XCTAssertEqual(session.editorMode, .isolate)
        XCTAssertTrue(session.canBrushScene)
        XCTAssertFalse(session.canPickScene)
        XCTAssertEqual(editing.selectedEntity?.id, entity.id)
        XCTAssertNil(editing.isolationEntity)
        editing.brushModel.brushRadius = 0
        editing.brushModel.placeBlocks = true
        editing.materialModel.blockIdentifier = "minecraft:gold_block"
        editing.setApplyImmediately(false)
        let ray = BlockRay(origin: SIMD3(4.5, 5, 2.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        editing.apply()
        await editing.waitForAction()
        await editing.isolationWork.wait()
        let point = BlockPosition(x: 4, y: 0, z: 2)
        let column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.sections[0]?.state(4, 0, 2).name, "minecraft:gold_block")
        XCTAssertTrue(editing.isolationMask?.contains(point) == true)
        XCTAssertEqual(
            editing.statusModel.history.worldActions, 1, editing.statusModel.history.entries.map(\.label).joined(separator: ", "))
        editing.undo()
        await editing.waitForAction()
        await editing.isolationWork.wait()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(4, 0, 2), .air)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        session.choosePointerTool(.select)
        XCTAssertTrue(root.workshop.activeEditor === session)
        session.showWorld()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertNotNil(editing.isolation)
        let unchangedSourceHistory = await original.document.history()
        XCTAssertEqual(unchangedSourceHistory, sourceHistory)
        await root.shutdown()
    }

    func testIsolatedIdleAndHurtChangePixelsWithoutChangingEntityData() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton")
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        original.select(entity)
        await original.waitForSelection()
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let session = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        let local = try XCTUnwrap(editing.selectedEntity)
        let texture = try SceneCapture.texture(in: session)
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 256, height: 160)
        let center = local.position + SIMD3(0, 1, 0)
        let eye = center + SIMD3(4, 2, -6)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(center - eye)), aspect: 1.6, inputAt: nil)
        var frame = viewport.sceneFrame(texture: texture, camera: camera)
        frame.selection = nil
        frame.auras = []
        frame.visibleArea = nil
        frame.guides = nil
        frame.view.distanceFog = false
        frame.time = 0
        frame.entityTime = 0
        let still = try await SceneCapture.pixels(frame, in: session)
        frame.animatedEntities = true
        frame.entityClip = .idle
        frame.entityTime = 0.8
        let idle = try await SceneCapture.pixels(frame, in: session)
        XCTAssertNotEqual(still, idle)
        session.selectModelClip(.hurt)
        await session.modelPlayback.preparation.wait()
        frame.hurtEntityKey = session.modelPlayback.hurtKey(in: editing)
        frame.animatedEntities = false
        frame.entityClip = .hurt
        frame.hurtProgress = 0.25
        let hurt = try await SceneCapture.pixels(frame, in: session)
        XCTAssertNotEqual(still, hurt)
        XCTAssertEqual(editing.selectedEntity?.data, local.data)
        XCTAssertFalse(editing.statusModel.isDirty)
        let localHistory = await editing.document.history()
        XCTAssertTrue(localHistory.entries.isEmpty)
        XCTAssertEqual(original.selectedEntity?.data, entity.data)
        await root.shutdown()
    }

    func testJigsawIsAMainModeThatLeavesIsolationAndKeepsItsProjectOnExit() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(BlockSelection(.zero, .init(x: 1, y: 0, z: 1)))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        try await session.application.jigsaw.openExample().value
        let project = session.application.jigsaw.identifier
        child.showJigsaw()
        XCTAssertEqual(session.editorMode, .jigsaw)
        XCTAssertNil(editing.isolation)
        session.choosePointerTool(.paint)
        XCTAssertEqual(session.editorMode, .jigsaw)
        XCTAssertTrue(session.application.jigsaw.shown)
        session.escapeWorkspace()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertEqual(session.application.jigsaw.identifier, project)
        await session.shutdown()
    }
}

@MainActor private final class IsolateInputWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
