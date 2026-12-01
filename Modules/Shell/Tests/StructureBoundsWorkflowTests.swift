import AppKit
import Document
import Editing
import Formats
import Meshing
import Metal
import PixelUI
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class StructureBoundsWorkflowTests: XCTestCase {
    func testIsolateFlightAndBoundsWithSixViewsOpenAndNoSelection() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(17, 8, 8))
        let worldFixture = try PlayerSaveScenario(nested: false)
        defer {
            fixture.remove()
            worldFixture.remove()
        }
        let parent = fixture.session
        parent.open(worldFixture.world, preparedMaterials: try TestResources.materials())
        await parent.waitForOpening()
        let worldEditing = try XCTUnwrap(parent.editing)
        XCTAssertNil(worldEditing.structure)
        XCTAssertEqual(parent.flightSpeed, 64)

        func distanceInOneFrame(_ session: DocumentSession, fast: Bool) -> Double {
            let start = session.camera.position
            session.input.active = true
            session.camera.keys = [ViewportKey.w]
            session.tick(at: 1, delta: 0.05, fast: fast)
            return simd_length(session.camera.position - start)
        }
        WorkspaceToolCommand.fly.perform(in: parent)
        XCTAssertTrue(parent.isFlying)
        XCTAssertEqual(distanceInOneFrame(parent, fast: false), 3.2, accuracy: 0.001)

        try await parent.workshop.openForEditing(fixture.file)
        let room = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        XCTAssertEqual(bounds.dimensions, SIMD3(17, 8, 8))
        editing.clear()
        await editing.waitForSelection()
        XCTAssertNil(editing.selectionRequest)
        XCTAssertTrue(room.sidePanelsShown)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true
        XCTAssertEqual(projections.mode, .sides)
        XCTAssertEqual(room.flightSpeed, 8)
        WorkspaceToolCommand.fly.perform(in: room)
        XCTAssertTrue(room.isFlying)
        XCTAssertEqual(distanceInOneFrame(room, fast: false), 0.4, accuracy: 0.001)
        XCTAssertEqual(distanceInOneFrame(room, fast: true), 1.6, accuracy: 0.001)
        XCTAssertEqual(parent.flightSpeed, 64)

        XCTAssertTrue(WorkspaceToolCommand.sections(in: editing, isIsolated: true).contains(.bounds))
        XCTAssertNil(WorkspaceToolCommand.bounds.disabledReason(in: room))
        WorkspaceToolCommand.bounds.perform(in: room)
        XCTAssertEqual(room.toolWorkspace, .bounds)
        XCTAssertTrue(room.cursorMode)
        XCTAssertTrue(room.sidePanelsShown)
        editing.prepareStructureBounds()
        await editing.waitForAction()
        let snapshot = try XCTUnwrap(editing.currentStructureBounds)
        let viewport = MetalViewport(session: room)
        viewport.frame = CGRect(x: 0, y: 0, width: 600, height: 480)
        viewport.layout()
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        viewport.updateGizmo(
            camera: CameraSnapshot(position: center - SIMD3(0, 0, 14), forward: SIMD3(0, 0, 1), aspect: 1.25, inputAt: nil))
        let handles = viewport.selectionHandles
        let face = try XCTUnwrap(handles.handles.first { $0.grip == .init(-1, 0, 0) })
        XCTAssertEqual(face.point.x, room.sceneControlBounds(viewport.bounds).maxX - 10, accuracy: 0.01)
        XCTAssertEqual(handles.handle(at: CGPoint(x: face.point.x, y: face.point.y + 9))?.grip, face.grip)
        let direction = try XCTUnwrap(face.vectors[0])
        let end = CGPoint(x: face.point.x - direction.x * 2, y: face.point.y - direction.y * 2)
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        }
        handles.mouseDown(with: try mouse(.leftMouseDown, at: face.point))
        XCTAssertTrue(handles.isDragging)
        handles.mouseDragged(with: try mouse(.leftMouseDragged, at: end))
        XCTAssertEqual(editing.documentRevision, snapshot.revision)
        XCTAssertEqual(editing.documentBounds, bounds)
        handles.mouseUp(with: try mouse(.leftMouseUp, at: end))
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, BlockSelection(bounds.lower.replacing(.x, with: bounds.lower.x - 2), bounds.upper))
        XCTAssertNil(editing.selectionRequest)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        await parent.shutdown()
    }

    private func openRoom(_ fixture: EditorFeedbackFixture) async throws -> DocumentSession {
        await fixture.open()
        fixture.session.editing?.selectDocument()
        fixture.session.isolateSelection()
        await fixture.session.workshop.waitUntilReady()
        let room = try XCTUnwrap(fixture.session.workshop.activeEditor)
        room.openTools(.bounds)
        room.editing?.prepareStructureBounds()
        await room.editing?.waitForAction()
        XCTAssertTrue(room.showsScene)
        XCTAssertEqual(room.toolWorkspace, .bounds)
        return room
    }

    func testPassengerInAdjacentStorageColumnProducesATrimOverlay() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let passenger = NBT.compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([0, 0, 0, 2]),
            "Pos": .list(type: 6, [.double(15.5), .double(1), .double(0.5)]),
        ])
        let root = NBT.compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 1]),
            "Pos": .list(type: 6, [.double(16.5), .double(0.5), .double(0.5)]), "Passengers": .list(type: 10, [passenger]),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(16, 2, 2), palette: [.air], indices: Array(repeating: 0, count: 64), objects: [], entities: [root])
        let file = fixture.root.appendingPathComponent("Passenger.nbt")
        try StructureFormat.write(value, to: file)
        try await fixture.session.workshop.openForEditing(file)
        let room = try XCTUnwrap(fixture.session.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        room.openTools(.bounds)
        editing.prepareStructureBounds()
        await editing.waitForAction()
        let original = try XCTUnwrap(editing.currentStructureBounds?.bounds)
        let kept = BlockSelection(original.lower, original.upper.replacing(.x, with: 14))
        editing.structureBoundsEditor.setTrimming(true)
        editing.proposeStructureBounds(kept, accepting: true)

        let viewport = MetalViewport(session: room)
        viewport.frame = CGRect(x: 0, y: 0, width: 256, height: 160)
        let texture = try SceneCapture.texture(in: room)
        let frame = viewport.sceneFrame(texture: texture, camera: camera())
        XCTAssertEqual(frame.guides?.resize, kept)
        XCTAssertEqual(frame.trimmedBounds, [BlockSelection(original.lower.replacing(.x, with: 15), original.upper)])
        XCTAssertEqual(editing.documentBounds, original)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.session.shutdown()
    }

    func testSafeResizeAndExplicitRedTrimKeepTheSourceAndShareOneUndoWithSize() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let sourceBytes = try Data(contentsOf: fixture.file)
        let room = try await openRoom(fixture)
        let editing = try XCTUnwrap(room.editing)
        let snapshot = try XCTUnwrap(editing.currentStructureBounds)
        let original = snapshot.bounds
        let safe = BlockSelection(original.lower, original.upper.replacing(.y, with: 2))
        editing.proposeStructureBounds(safe, accepting: true)
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, safe)
        XCTAssertEqual(editing.isolation, safe)
        editing.prepareStructureBounds()
        await editing.waitForAction()
        let clipped = BlockSelection(safe.lower, safe.upper.replacing(.x, with: 15))
        editing.proposeStructureBounds(clipped)
        XCTAssertEqual(editing.structureBoundsEditor.bounds, safe)
        editing.structureBoundsEditor.setTrimming(true)
        editing.proposeStructureBounds(clipped, accepting: true)
        XCTAssertEqual(editing.documentBounds, safe)
        XCTAssertTrue(editing.structureBoundsEditor.removesContents)
        let viewport = MetalViewport(session: room)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let texture = try SceneCapture.texture(in: room, width: 800, height: 600)
        let camera = self.camera()
        await editing.isolationWork.wait()
        let frame = viewport.sceneFrame(texture: texture, camera: camera)
        XCTAssertEqual(frame.guides?.resize, clipped)
        XCTAssertFalse(frame.trimmedBounds.isEmpty)
        let pixels = try await SceneCapture.pixels(frame, in: room)
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 3200, bitsPerPixel: 32))
        let destination = try XCTUnwrap(bitmap.bitmapData)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            destination[i] = pixels[i + 2]
            destination[i + 1] = pixels[i + 1]
            destination[i + 2] = pixels[i]
            destination[i + 3] = pixels[i + 3]
        }
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "/private/tmp/structura-bounds-scene.png"))
        let beforeApply = await editing.document.history()
        XCTAssertEqual(beforeApply.entries.count, 1)
        room.escapeWorkspace()
        XCTAssertNil(editing.structureBoundsEditor.draft)
        XCTAssertEqual(room.toolWorkspace, .bounds)
        editing.proposeStructureBounds(clipped)
        editing.applyStructureBounds()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, clipped)
        XCTAssertEqual(editing.isolation, clipped)
        let accepted = await editing.document.history()
        XCTAssertEqual(accepted.entries.map(\.label), ["Resize structure", "Trim structure"])
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, safe)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, clipped)
        let output = fixture.root.appendingPathComponent("trimmed.nbt")
        try await editing.saveAccepted(destination: output)
        let saved = try StructureSource(file: output)
        XCTAssertEqual(saved.bounds, clipped)
        XCTAssertEqual(saved.clipboard.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(saved.clipboard.entities?.first?["CustomCow"], .long(42))
        editing.undo()
        await editing.waitForAction()
        try await editing.saveAccepted()
        let restored = try StructureSource(file: output)
        XCTAssertEqual(restored.bounds, safe)
        XCTAssertEqual(restored.clipboard.state(.init(x: 31, y: 0, z: 0))?.name, "minecraft:stone")
        editing.redo()
        await editing.waitForAction()
        try await editing.saveAccepted()
        XCTAssertEqual(try StructureSource(file: output).bounds, clipped)
        XCTAssertEqual(try Data(contentsOf: fixture.file), sourceBytes)
        XCTAssertEqual(fixture.session.editing?.documentRevision, 0)
        await fixture.session.shutdown()
    }

    func testTrimGestureColorsOnlyDiscardedContentsAndKeepsASafeSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let room = try await openRoom(fixture)
        let editing = try XCTUnwrap(room.editing)
        let start = try XCTUnwrap(editing.currentStructureBounds)
        let retained = BlockPosition(x: 2, y: 0, z: 4)
        let selection = BlockSelection(retained, retained)
        editing.select(selection)
        await editing.waitForSelection()
        editing.structureBoundsEditor.setTrimming(true)
        let view = SelectionBoundsHandles(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.resized = { editing.proposeStructureBounds(BlockSelection($0, $1), accepting: true) }

        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        }

        func drag(_ snapshot: StructureBoundsSnapshot, axis: Int) throws -> CGPoint {
            view.update(camera: camera(), a: snapshot.bounds.lower, b: snapshot.bounds.upper, enabled: true, structure: snapshot, trimming: true)
            let face = try XCTUnwrap(view.handles.first { $0.grip == (axis == 1 ? .init(0, 1, 0) : .init(1, 0, 0)) })
            let vector = try XCTUnwrap(face.vectors[axis])
            let end = CGPoint(x: face.point.x - vector.x, y: face.point.y - vector.y)
            view.mouseDown(with: try event(.leftMouseDown, at: face.point))
            view.mouseDragged(with: try event(.leftMouseDragged, at: end))
            return end
        }

        func drawsRed() throws -> Bool {
            let pixels = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 3200, bitsPerPixel: 32))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: pixels))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            view.draw(view.bounds)
            let bytes = try XCTUnwrap(pixels.bitmapData)
            return stride(from: 0, to: pixels.bytesPerRow * pixels.pixelsHigh, by: 4).contains { index in
                let red = Int(bytes[index])
                return bytes[index + 3] > 96 && red > Int(bytes[index + 1]) + 32 && red > Int(bytes[index + 2]) + 32
            }
        }

        let safeEnd = try drag(start, axis: 1)
        XCTAssertFalse(try drawsRed())
        view.mouseUp(with: try event(.leftMouseUp, at: safeEnd))
        await editing.waitForAction()
        let safe = BlockSelection(start.bounds.lower, start.bounds.upper.replacing(.y, with: start.bounds.upper.y - 1))
        XCTAssertEqual(editing.documentBounds, safe)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertTrue(editing.structureBoundsEditor.outside.isEmpty)
        editing.prepareStructureBounds()
        await editing.waitForAction()
        let accepted = try XCTUnwrap(editing.currentStructureBounds)

        let trimEnd = try drag(accepted, axis: 0)
        XCTAssertTrue(try drawsRed())
        view.mouseUp(with: try event(.leftMouseUp, at: trimEnd))
        let trimmed = BlockSelection(safe.lower, safe.upper.replacing(.x, with: safe.upper.x - 1))
        XCTAssertEqual(editing.documentBounds, safe)
        XCTAssertEqual(editing.structureBoundsEditor.draft, trimmed)
        XCTAssertFalse(editing.structureBoundsEditor.outside.isEmpty)
        editing.applyStructureBounds()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, trimmed)
        XCTAssertNil(editing.selection)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, safe)
        let restored = try await editing.document.readSelection(BlockSelection(.init(x: safe.upper.x, y: 0, z: 0), .init(x: safe.upper.x, y: 0, z: 0)))
        XCTAssertEqual(restored.state(.zero)?.name, "minecraft:stone")
        await fixture.session.shutdown()
    }

    func testFaceDragOnlyPublishesOnReleaseClampsToContentsAndCancelRejectsLateMouseUp() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let room = try await openRoom(fixture)
        let editing = try XCTUnwrap(room.editing)
        let snapshot = try XCTUnwrap(editing.currentStructureBounds)
        let view = SelectionBoundsHandles(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.update(camera: camera(), a: snapshot.bounds.lower, b: snapshot.bounds.upper, enabled: true, structure: snapshot)
        XCTAssertTrue(view.handles.allSatisfy { $0.grip.axes.count == 1 })
        let face = try XCTUnwrap(view.handles.first { $0.grip == .init(0, 1, 0) })
        let direction = try XCTUnwrap(face.vectors[1])
        var result: BlockSelection?
        var publications = 0
        view.resized = {
            result = BlockSelection($0, $1)
            publications += 1
        }
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        }
        view.mouseDown(with: try event(.leftMouseDown, face.point))
        let end = CGPoint(x: face.point.x - direction.x * 20, y: face.point.y - direction.y * 20)
        let started = ContinuousClock.now
        for _ in 0..<200 { view.mouseDragged(with: try event(.leftMouseDragged, end)) }
        XCTAssertLessThan(started.duration(to: .now), .seconds(2))
        XCTAssertEqual(publications, 0)
        XCTAssertEqual(editing.documentRevision, snapshot.revision)
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(result?.upper.y, snapshot.occupied?.upper.y)
        XCTAssertEqual(publications, 1)
        view.mouseDown(with: try event(.leftMouseDown, face.point))
        view.mouseDragged(with: try event(.leftMouseDragged, end))
        XCTAssertTrue(view.cancelGesture())
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(publications, 1)
        await fixture.session.shutdown()
    }

    func testFarFaceCanTrimFromAStraightViewAndUsesTheCurrentTrimSetting() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let room = try await openRoom(fixture)
        let editing = try XCTUnwrap(room.editing)
        let snapshot = try XCTUnwrap(editing.currentStructureBounds)
        let bounds = snapshot.bounds
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        let viewport = MetalViewport(session: room)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        let handles = viewport.selectionHandles
        let directions: [SIMD3<Double>] = [SIMD3(0, 0, 1), simd_normalize(SIMD3(-1, -1, 1))]
        for direction in directions {
            viewport.updateGizmo(
                camera: CameraSnapshot(position: center - direction * 45, forward: SIMD3<Float>(direction), aspect: 4 / 3, inputAt: nil))
            XCTAssertEqual(handles.handles.count, 6)
            for handle in handles.handles { XCTAssertEqual(handles.handle(at: handle.point)?.grip, handle.grip) }
        }
        viewport.updateGizmo(camera: CameraSnapshot(position: center - SIMD3(0, 0, 45), forward: SIMD3(0, 0, 1), aspect: 4 / 3, inputAt: nil))
        let far = try XCTUnwrap(handles.handles.first { $0.grip == .init(0, 0, 1) })
        let vector = try XCTUnwrap(far.vectors[2])
        let end = CGPoint(x: far.point.x - 2 * vector.x, y: far.point.y - 2 * vector.y)
        func drag() throws {
            for (type, point) in [(NSEvent.EventType.leftMouseDown, far.point), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                        pressure: 0))
                switch type {
                case .leftMouseDown:
                    handles.mouseDown(with: event)
                    XCTAssertTrue(handles.isDragging)
                case .leftMouseDragged: handles.mouseDragged(with: event)
                default: handles.mouseUp(with: event)
                }
            }
        }
        try drag()
        XCTAssertNil(editing.structureBoundsEditor.draft)
        editing.structureBoundsEditor.setTrimming(true)
        try drag()
        let cropped = BlockSelection(bounds.lower, bounds.upper.replacing(.z, with: bounds.upper.z - 2))
        XCTAssertEqual(editing.structureBoundsEditor.draft, cropped)
        XCTAssertFalse(editing.structureBoundsEditor.outside.isEmpty)
        XCTAssertEqual(editing.documentBounds, bounds)
        editing.applyStructureBounds()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, cropped)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, bounds)
        await fixture.session.shutdown()
    }

    func testBoundsPanelFitsAndRendersOffscreenWithExactSizeAndTrimFeedback() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let room = try await openRoom(fixture)
        let editing = try XCTUnwrap(room.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.structureBoundsEditor.setTrimming(true)
        editing.proposeStructureBounds(BlockSelection(bounds.lower, bounds.upper.replacing(.x, with: 15)))
        var hosts: [NSView] = []
        for dark in [false, true] {
            editing.structureBoundsEditor.setTrimming(true)
            editing.proposeStructureBounds(BlockSelection(bounds.lower, bounds.upper.replacing(.x, with: 15)))
            let host = NSHostingView(
                rootView: StructureBoundsPanel(editing: editing).padding(8).frame(width: 320).font(Appearance.body).buttonStyle(PixelButtonStyle()).toggleStyle(
                    PixelToggleStyle()
                ).preferredColorScheme(dark ? .dark : .light).background(Appearance.paper))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = CGRect(x: 0, y: 0, width: 320, height: 250)
            hosts.append(host)
            await waitForLayout(host)
            XCTAssertLessThanOrEqual(host.fittingSize.width, 320)
            XCTAssertLessThanOrEqual(host.fittingSize.height, 250)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: "/private/tmp/structura-bounds-\(dark ? "dark" : "light").png"))
        }
        withExtendedLifetime(hosts) {}
        await fixture.session.shutdown()
    }

    private func camera() -> CameraSnapshot {
        CameraSnapshot(position: SIMD3(50, 40, -40), forward: simd_normalize(SIMD3<Float>(-34, -36, 44)), aspect: 4 / 3, inputAt: nil, orthographicSpan: 72)
    }

    func testFaceKeysKeepTheirHandleAfterResizeAndOldContextCannotAcceptTheNextResize() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let room = try await openRoom(fixture)
        let editing = try XCTUnwrap(room.editing)
        let before = try XCTUnwrap(editing.documentBounds)
        let viewport = MetalViewport(session: room)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        viewport.updateGizmo(camera: camera())
        let handles = viewport.selectionHandles
        let face = try XCTUnwrap(handles.handles.first { $0.grip == .init(0, 1, 0) })
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: face.point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
                ))
        }
        handles.mouseDown(with: try event(.leftMouseDown))
        handles.mouseUp(with: try event(.leftMouseUp))
        for amount in 1...2 {
            XCTAssertTrue(handles.nudge(direction: nil, vertical: 1, step: 1))
            viewport.updateGizmo(camera: camera())
            XCTAssertNotNil(handles.active)
            await editing.waitForAction()
            editing.prepareStructureBounds()
            await editing.waitForAction()
            viewport.updateGizmo(camera: camera())
            XCTAssertNotNil(handles.active)
            XCTAssertEqual(editing.documentBounds?.upper.y, before.upper.y + amount)
        }
        let accepted = editing.documentBounds
        let staleResize = handles.resized
        room.closeTools()
        staleResize?(before.lower, before.upper)
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, accepted)
        await fixture.session.shutdown()
    }
}
