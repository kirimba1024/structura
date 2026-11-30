import AppKit
import Editing
import Formats
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkspaceEscapeTests: XCTestCase {
    func testToolContextsCloseBeforeTheirPreparedEditAndMatchTheCloseButton() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        let area = BlockSelection(.zero, .init(x: 1, y: 0, z: 1))
        for section in ToolSection.allCases where section != .cleanup && section != .projections {
            if section == .wiki { session.choosePointerTool(.paint) }
            let tool = editing.brushModel.pointerTool
            session.openTools(section)
            let preview = try await preparePreview(in: editing, selection: area)
            let ticket = editing.previewTicket
            let camera = session.camera.position
            session.escapeWorkspace()
            XCTAssertNil(session.toolWorkspace, section.rawValue)
            XCTAssertFalse(session.replacementShown, section.rawValue)
            XCTAssertNotNil(editing.preview, section.rawValue)
            XCTAssertEqual(editing.previewHistoryID, preview, section.rawValue)
            XCTAssertEqual(editing.previewTicket, ticket, section.rawValue)
            XCTAssertTrue(editing.canApplyPreview, section.rawValue)
            XCTAssertEqual(editing.selection, area, section.rawValue)
            XCTAssertEqual(session.camera.position, camera, section.rawValue)
            XCTAssertEqual(session.selectedPointerTool, tool, section.rawValue)
            session.openTools(section)
            session.closeToolControls()
            XCTAssertNil(session.toolWorkspace, section.rawValue)
            XCTAssertFalse(session.replacementShown, section.rawValue)
            XCTAssertNotNil(editing.preview, section.rawValue)
            XCTAssertEqual(editing.previewHistoryID, preview, section.rawValue)
            XCTAssertEqual(editing.previewTicket, ticket, section.rawValue)
            XCTAssertEqual(session.selectedPointerTool, tool, section.rawValue)
            editing.cancel()
            await editing.previewWork.wait()
            session.choosePointerTool(.select)
        }
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testMapEscapeClosesTheMapThenPreviewThenSelectionAndIgnoresKeyRepeat() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        session.openMap(.top)
        let area = BlockSelection(.zero, .init(x: 1, y: 0, z: 1))
        let preview = try await preparePreview(in: editing, selection: area)
        let ticket = editing.previewTicket
        let viewport = MetalViewport(session: session)
        XCTAssertTrue(session.maps.shown)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try escape()))
        XCTAssertEqual(session.destination, .scene)
        XCTAssertFalse(session.maps.shown)
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.previewHistoryID, preview)
        XCTAssertEqual(editing.previewTicket, ticket)
        XCTAssertEqual(editing.selection, area)
        for _ in 0..<4 {
            XCTAssertTrue(viewport.handleWorkspaceKey(with: try escape(repeating: true)))
            XCTAssertNotNil(editing.preview)
            XCTAssertEqual(editing.selection, area)
            XCTAssertNil(session.sheet)
        }
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try escape()))
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selection, area)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try escape()))
        XCTAssertFalse(session.hasSelection)
        XCTAssertNil(session.sheet)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testIsolateCleanupEscapeKeepsTheEditAndReturnsOnlyAfterLowerLevels() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let original = try Data(contentsOf: fixture.file)
        let area = BlockSelection(.zero, .init(x: 2, y: 0, z: 2))
        source.select(area)
        await source.waitForSelection()
        let sourceRevision = await source.document.revision
        let sourceCamera = root.camera.position
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        child.openTools(.cleanup)
        let preview = try await preparePreview(in: editing, selection: area)
        let ticket = editing.previewTicket
        let revision = await editing.document.revision
        child.escapeWorkspace()
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertNil(child.toolWorkspace)
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.previewHistoryID, preview)
        XCTAssertEqual(editing.previewTicket, ticket)
        XCTAssertTrue(editing.canApplyPreview)
        XCTAssertEqual(editing.selection, area)
        child.escapeWorkspace()
        await editing.previewWork.wait()
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selection, area)
        child.escapeWorkspace()
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertFalse(child.hasSelection)
        child.escapeWorkspace()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertEqual(root.camera.position, sourceCamera)
        XCTAssertEqual(source.selection, area)
        let sourceAfter = await source.document.revision
        let after = await editing.document.revision
        XCTAssertEqual(sourceAfter, sourceRevision)
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await root.shutdown()
    }

    func testGeneratedPreviewStillAppliesAndUndoesAfterClosingItsFormWithEscape() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let bounds = await editing.document.bounds
        editing.select(BlockSelection(.zero, .init(x: 2, y: 0, z: 2)))
        await editing.waitForSelection()
        session.openTools(.generation)
        editing.generationModel.profile.depth = 4
        editing.generationModel.profile.rim = 0
        editing.generationModel.profile.bulge = 0
        editing.generationModel.profile.soil = 1
        editing.generationModel.profile.clearance = 1
        editing.generateStructure(.ground)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        XCTAssertTrue(editing.hasGenerationPreview)
        let preview = editing.previewHistoryID
        session.escapeWorkspace()
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(editing.previewHistoryID, preview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertEqual(EditorCommand.undo.title(in: session), "Undo Generate ground")
        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        await editing.previewWork.wait()
        let undoneBounds = await editing.document.bounds
        XCTAssertEqual(undoneBounds, bounds)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.hasGenerationPreview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testDirtyDataEscapeRejectsItsInputBeforeClosingTheEditor() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.dataEditor)
        let root = try SNBT.decode(editing.objectModel.objectNBT)
        editing.objectModel.objectNBT = try SNBT.encode(NBTPath(components: [.key("CustomChest")]).replacing(in: root, with: .long(101)))
        editing.proposeNBT()
        await editing.waitForDataChange()
        XCTAssertNotNil(editing.preview)
        session.escapeWorkspace()
        await session.dataWork.waitForAcceptance()
        await editing.previewWork.wait()
        XCTAssertEqual(session.dataEditor?.id, context.id)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(99))
        session.escapeWorkspace()
        XCTAssertNil(session.dataEditor)
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    private func preparePreview(in editing: EditingSession, selection: BlockSelection) async throws -> UUID {
        editing.setApplyImmediately(false)
        editing.select(selection)
        await editing.waitForSelection()
        editing.propose(erase: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        _ = try XCTUnwrap(editing.preview, editing.statusModel.message)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        return editing.previewHistoryID
    }

    private func escape(repeating: Bool = false) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: repeating, keyCode: ViewportKey.escape))
    }
}
