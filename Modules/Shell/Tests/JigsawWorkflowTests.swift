import AppKit
import Document
import Editing
import JigsawCore
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawWorkflowTests: XCTestCase {
    func testViewerBlocksAllEditorCommandsAndKeepsSourceHistoryAndFiles() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let before = await source.document.snapshot()
        let history = await source.document.history()
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let scene = try XCTUnwrap(root.workshop.activeEditor, root.application.jigsaw.error)
        let shown = try XCTUnwrap(scene.editing)
        let shownBefore = await shown.document.snapshot()
        let project = root.application.jigsaw.project
        for session in [root, scene] {
            XCTAssertEqual(session.commandContext, .jigsaw)
            XCTAssertFalse(session.canChangeEditorMode)
            session.pasteClipboard()
            session.copySelection(.move)
            session.openPalette()
            session.openTemplateFields()
            XCTAssertFalse(session.templateFieldsShown)
            XCTAssertFalse(session.canChoosePalette)
            XCTAssertFalse(session.prepareMapSelection())
            XCTAssertThrowsError(try session.placeCopy(fixture.value, blocks: true, creatures: true))
            for command in EditorCommand.allCases {
                XCTAssertFalse(command.enabled(in: session), command.title)
                command.perform(in: session)
            }
            for command in WorkspaceCommand.allCases {
                XCTAssertFalse(command.enabled(in: session), command.title)
                command.perform(in: session)
            }
            session.choosePointerTool(.paint)
            session.choosePointerTool(.erase)
            XCTAssertFalse(session.canBrushScene)
            XCTAssertFalse(session.canManipulateScene)
        }
        let after = await source.document.snapshot()
        let shownAfter = await shown.document.snapshot()
        let afterHistory = await source.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(shownAfter.stateDigest, shownBefore.stateDigest)
        XCTAssertEqual(shownAfter.revision, shownBefore.revision)
        XCTAssertEqual(root.application.jigsaw.project, project)
        XCTAssertTrue(root.application.pendingChanges.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        let closes = await scene.confirmClose()
        XCTAssertTrue(closes)
        await root.shutdown()
    }

    func testFailedReplacementKeepsTheCurrentViewerCameraAndSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let scene = try XCTUnwrap(root.workshop.activeEditor)
        scene.camera.position += SIMD3(4, 2, 3)
        let camera = scene.cameraPresentation
        let workspace = root.application.jigsaw
        workspace.selectedInstance = "hall"
        let project = workspace.project
        do {
            try await root.openJigsawFileNow(fixture.root.appendingPathComponent("missing.structurajigsaw"))
            XCTFail("Missing input must fail")
        } catch {}
        XCTAssertTrue(root.workshop.activeEditor === scene)
        XCTAssertEqual(scene.cameraPresentation, camera)
        XCTAssertEqual(workspace.selectedInstance, "hall")
        XCTAssertEqual(workspace.project, project)
        await root.shutdown()
    }

    func testUnderlyingPlacementCannotEnableManipulationWhileTheViewerIsOpen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        root.choosePointerTool(.paint)
        try editing.placeCopy(fixture.value, blocks: true, creatures: true)
        let before = await editing.document.snapshot()
        XCTAssertTrue(root.canManipulateScene)
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        XCTAssertTrue(root.workshop.activeEditor?.isJigsawAssembly == true)
        XCTAssertEqual(root.selectedPointerTool, .paint)
        XCTAssertTrue(editing.preview?.isPlacement == true)
        XCTAssertFalse(root.canManipulateScene)
        XCTAssertFalse(root.canBrushScene)
        XCTAssertFalse(EditorCommand.apply.enabled(in: root))
        root.workshop.returnToDocument()
        XCTAssertTrue(root.canManipulateScene)
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        await root.shutdown()
    }
}
