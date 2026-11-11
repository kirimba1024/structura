import AppKit
import Document
import Editing
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class ToolGestureCancellationTests: XCTestCase {
    func testEscapeBeforeReleaseCancelsPaintEraseTerrainAndStampsInBothApplyModes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        session.camera.position = SIMD3(12.5, 20, 4.5)
        session.camera.pitch = 90
        let point = CGPoint(x: 400, y: 300)
        let selected = BlockSelection(.init(x: 9, y: 0, z: 4), .init(x: 10, y: 1, z: 5))
        for immediate in [false, true] {
            for mode in ["paint", "erase", "raise", "lower", "level", "smooth", "structure", "entity"] {
                session.choosePointerTool(mode == "erase" ? .erase : .paint, terrain: ["raise", "lower", "level", "smooth"].contains(mode))
                editing.setApplyImmediately(immediate)
                editing.select(selected)
                editing.brushModel.brushRadius = 0
                if let operation = BrushOperation(rawValue: mode.capitalized) { editing.brushModel.brushOperation = operation }
                if mode == "structure" || mode == "entity" {
                    let value =
                        mode == "structure"
                        ? BlockClipboard(
                            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:dirt", properties: [:])], indices: [0], objects: [])
                        : BlockClipboard(
                            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [],
                            entities: [.compound(["id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(0.25), .double(0), .double(0.25)])])],
                            entityScope: .entity)
                    try editing.placeCopy(value, blocks: mode == "structure", creatures: mode == "entity", stamping: true)
                }
                session.input.active = true
                session.input.prefersLook = false
                let destination = session.destination
                let palette = session.paletteTab
                let before = await editing.document.status()
                viewport.mouseDown(with: try mouse(.leftMouseDown, point))
                await editing.waitForStroke()
                await editing.placement.waitForStamping()
                XCTAssertTrue(editing.brushModel.strokeActive || editing.placement.drawingStructureStroke, "\(mode), immediate=\(immediate)")
                XCTAssertTrue(viewport.handleWorkspaceKey(with: try escape()))
                viewport.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 450, y: 320)))
                viewport.mouseUp(with: try mouse(.leftMouseUp, point))
                await editing.waitForStroke()
                await editing.placement.waitForStamping()
                await editing.waitForAction()
                await editing.previewWork.wait()
                let after = await editing.document.status()
                XCTAssertEqual(after.revision, before.revision, mode)
                XCTAssertFalse(after.isDirty, mode)
                XCTAssertFalse(after.canUndo, mode)
                XCTAssertFalse(editing.brushModel.strokeActive, mode)
                XCTAssertFalse(editing.placement.drawingStructureStroke, mode)
                XCTAssertNil(editing.preview, mode)
                XCTAssertNil(editing.entityStrokePreview, mode)
                XCTAssertNil(editing.terrainStrokeOutline, mode)
                XCTAssertEqual(editing.selection, selected, mode)
                XCTAssertEqual(session.destination, destination, mode)
                XCTAssertEqual(session.paletteTab, palette, mode)
                XCTAssertEqual(editing.isStamping, mode == "structure" || mode == "entity", mode)
                editing.placement.stopStamping()
            }
        }
        await session.shutdown()
    }

    func testWorkspaceEscapeKeepsTheActiveStampAndRejectsLateReleaseWithoutAViewport() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.setApplyImmediately(true)
        editing.retainClipboard(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:dirt", properties: [:])], indices: [0], objects: []))
        editing.paste(stamping: true)
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(12.5)))
        await editing.placement.waitForStamping()
        session.escapeWorkspace()
        editing.releaseStructureStroke(fixture.ray(14.5))
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        let status = await editing.document.status()
        XCTAssertFalse(status.canUndo)
        session.escapeWorkspace()
        XCTAssertFalse(editing.isStamping)
        await session.shutdown()
    }

    func testEscapeRestoresThePreviousMovePreviewBeforeLateRelease() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let viewport = MetalViewport(session: session)
        session.choosePointerTool(.select)
        editing.setApplyImmediately(true)
        editing.select(.init(.init(x: 4, y: 0, z: 4), .init(x: 5, y: 0, z: 5)))
        editing.copy(.move)
        await editing.waitForAction()
        let initial = try XCTUnwrap(editing.preview?.placement)
        let preview = editing.previewHistoryState
        let revision = await editing.document.revision
        session.entityDrag.begin(BlockRay(origin: SIMD3(4.5, 5, 4.5), direction: SIMD3(0, -1, 0)), editing: editing, session: session)
        session.entityDrag.move(BlockRay(origin: SIMD3(12.5, 5, 4.5), direction: SIMD3(0, -1, 0)))
        await session.entityDrag.waitUntilIdle()
        XCTAssertNotEqual(editing.preview?.placement?.origin, initial.origin)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try escape()))
        session.entityDrag.release(BlockRay(origin: SIMD3(14.5, 5, 4.5), direction: SIMD3(0, -1, 0)))
        await session.entityDrag.waitUntilIdle()
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.origin, initial.origin)
        XCTAssertEqual(editing.preview?.placement?.clipboard.indices, initial.clipboard.indices)
        XCTAssertEqual(editing.preview?.placement?.clipboard.entities, initial.clipboard.entities)
        XCTAssertEqual(editing.previewHistoryState, preview)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        await session.shutdown()
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }

    private func escape() throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: ViewportKey.escape))
    }
}
