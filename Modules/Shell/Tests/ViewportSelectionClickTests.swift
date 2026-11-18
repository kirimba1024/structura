import AppKit
import Formats
import Meshing
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ViewportSelectionClickTests: XCTestCase {
    func testNativeHorseClicksKeepThePoseCameraAndHistoryAcrossFirstAndRepeatedSelections() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:horse")
        defer { fixture.remove() }
        var value = fixture.value
        value.entities = try (value.entities ?? []).enumerated().map { index, node in
            guard case .compound(var fields) = node else { throw WorldError.invalid("Expected horse") }
            fields["Pos"] = .list(type: 6, [.double(3 + Double(index) * 6), .double(1), .double(2.5)])
            fields["Rotation"] = .list(type: 5, [.float(Float(index * 65)), .float(20)])
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let shapes = try XCTUnwrap(editing.entityShapes)
        let entities = try WorldEntity.read(.list(type: 10, value.entities ?? []))
        let input = SelectionClickInput(session: session)
        defer { input.close() }
        let before = await editing.document.snapshot().stateDigest
        let preview = editing.previewTicket
        for index in [0, 1, 0, 0] {
            let shape = try await shapes.shape(entities[index])
            let head = try XCTUnwrap(shape).labelPosition()
            session.camera.position = head + SIMD3(0, 6, 0)
            session.camera.yaw = 0
            session.camera.pitch = 90
            let camera = session.cameraPresentation
            _ = try input.click(count: 1)
            await editing.waitForSelection()
            XCTAssertEqual(editing.selectedEntity, entities[index])
            XCTAssertEqual(editing.selectedEntity?.data["Rotation"], entities[index].data["Rotation"])
            XCTAssertEqual(session.cameraPresentation, camera)
            XCTAssertEqual(editing.previewTicket, preview)
            XCTAssertNil(editing.preview)
            XCTAssertFalse(session.entityDrag.isActive)
            XCTAssertFalse(session.entityTransform.enabled)
            let after = await editing.document.snapshot().stateDigest
            XCTAssertEqual(after, before)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
        }
        await session.shutdown()
    }

    func testOnlyTheThirdClickFramesAndNewSelectionControlsKeepTheClickSequence() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let input = SelectionClickInput(session: session)
        defer { input.close() }
        let initial = session.cameraPresentation
        for count in 1...3 {
            let receiver = try input.click(count: count)
            XCTAssertTrue(receiver === input.viewport)
            await editing.waitForSelection()
            await session.waitForFraming()
            XCTAssertEqual(editing.selection, BlockSelection(.init(x: 12, y: 0, z: 4), .init(x: 12, y: 0, z: 4)))
            if count < 3 { XCTAssertEqual(session.cameraPresentation, initial) }
            if count == 1 {
                input.viewport.updateGizmo(
                    camera: CameraSnapshot(position: session.camera.position, forward: session.camera.forward, aspect: 4 / 3, inputAt: nil))
                XCTAssertFalse(input.viewport.hitTest(input.point, event: nil) === input.viewport)
            }
        }
        XCTAssertNotEqual(session.cameraPresentation, initial)
        let framed = session.cameraPresentation
        _ = try input.click(count: 4)
        await editing.waitForSelection()
        await session.waitForFraming()
        XCTAssertEqual(session.cameraPresentation, framed)
        XCTAssertFalse(editing.hasUnsavedChanges)
        await session.shutdown()
    }

    func testShiftAndDragKeepTheirSelectionBehaviorWithoutFraming() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let input = SelectionClickInput(session: session)
        defer { input.close() }
        let checkpoint = AsyncTestCheckpoint(
            (
                camera: session.cameraPresentation,
                region: BlockSelection(.init(x: 10, y: 0, z: 4), .init(x: 12, y: 0, z: 4))
            ))
        editing.choose(checkpoint.value.region.lower, extending: false)
        _ = try input.click(count: 3, modifiers: [.shift])
        await editing.waitForSelection()
        await session.waitForFraming()
        XCTAssertEqual(editing.selection, checkpoint.value.region)
        XCTAssertEqual(session.cameraPresentation, checkpoint.value.camera)
        _ = try input.click(count: 3, dragging: true)
        await editing.waitForSelection()
        await session.waitForFraming()
        XCTAssertEqual(editing.selection, checkpoint.value.region)
        XCTAssertEqual(session.cameraPresentation, checkpoint.value.camera)
        XCTAssertFalse(editing.hasUnsavedChanges)
        await session.shutdown()
    }

    func testMissDoesNotFrameThePreviousSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let input = SelectionClickInput(session: session)
        defer { input.close() }
        editing.choose(.init(x: 12, y: 0, z: 4), extending: false)
        session.camera.pitch = -90
        let initial = session.cameraPresentation
        _ = try input.click(count: 3)
        await editing.waitForSelection()
        await session.waitForFraming()
        XCTAssertEqual(session.cameraPresentation, initial)
        XCTAssertNil(session.framingMessage)
        await session.shutdown()
    }

    func testFramingWaitsForSuccessfulPickingAndRejectsLaterInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entities = try XCTUnwrap(fixture.value.entities)
        session.viewOptions.showsCreatures = true
        for change in ["none", "camera", "selection", "tool", "player-route", "player-selection"] {
            session.choosePointerTool(.select)
            session.camera.position = SIMD3(12.5, 12, 4.5)
            session.camera.yaw = 0
            session.camera.pitch = 90
            let anchor = BlockPosition(x: 9, y: 0, z: 4)
            editing.choose(anchor, extending: false)
            let began = expectation(description: "Target read started")
            let gate = SelectionClickGate(began: began)
            var ray = fixture.ray(12.5)
            ray.entityShape = { _ in
                await gate.wait()
                return nil
            }
            if change.hasPrefix("player-") { ray.additionalEntities = try WorldEntity.read(.list(type: 10, entities)) }
            session.pickTarget(ray, extending: false, framing: true)
            let pending = editing.selectionModel.picking.task
            await fulfillment(of: [began], timeout: 2)
            XCTAssertEqual(editing.selection, BlockSelection(anchor, anchor))
            XCTAssertNil(session.framingMessage)
            if change == "camera" { session.moveCamera(to: SIMD3(18, 20, 6)) }
            if change == "selection" || change == "player-selection" { editing.choose(.init(x: 15, y: 0, z: 4), extending: false) }
            if change == "tool" { session.choosePointerTool(.paint) }
            let initial = session.cameraPresentation
            await gate.release()
            await pending?.value
            await session.scenePlayer.waitUntilIdle()
            await session.waitForFraming()
            if change == "none" || change == "player-route" {
                XCTAssertEqual(editing.selection, BlockSelection(.init(x: 12, y: 0, z: 2), .init(x: 12, y: 0, z: 2)))
                XCTAssertNotEqual(session.cameraPresentation, initial)
            } else {
                XCTAssertEqual(session.cameraPresentation, initial)
            }
        }
        await session.shutdown()
    }
}

@MainActor private final class SelectionClickInput {
    let window: NSWindow
    let viewport: MetalViewport
    let point = CGPoint(x: 640, y: 480)

    init(session: DocumentSession) {
        session.startSelecting()
        let frame = CGRect(x: 0, y: 0, width: 1280, height: 960)
        window = SelectionClickWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        viewport = MetalViewport(session: session)
        viewport.frame = frame
        window.contentView = viewport
        window.makeFirstResponder(viewport)
        session.camera.position = SIMD3(12.5, 12, 4.5)
        session.camera.yaw = 0
        session.camera.pitch = 90
        viewport.updateInput(modifiers: [])
    }

    func click(count: Int, modifiers: NSEvent.ModifierFlags = [], dragging: Bool = false) throws -> NSView {
        let down = try event(.leftMouseDown, count: count, modifiers: modifiers)
        let receiver = viewport.hitTest(point, event: down) ?? viewport
        receiver.mouseDown(with: down)
        if dragging { receiver.mouseDragged(with: try event(.leftMouseDragged, count: count, offset: 12, modifiers: modifiers)) }
        receiver.mouseUp(with: try event(.leftMouseUp, count: count, offset: dragging ? 12 : 0, modifiers: modifiers))
        return receiver
    }

    private func event(_ type: NSEvent.EventType, count: Int, offset: CGFloat = 0, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: point.x + offset, y: point.y), modifierFlags: modifiers, timestamp: Double(count) * 0.1,
                windowNumber: window.windowNumber, context: nil, eventNumber: count, clickCount: count, pressure: 0))
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}

@MainActor private final class SelectionClickWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

private actor SelectionClickGate {
    let began: XCTestExpectation
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var released = false

    init(began: XCTestExpectation) { self.began = began }

    func wait() async {
        guard !released else { return }
        if waiters.isEmpty { began.fulfill() }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}
