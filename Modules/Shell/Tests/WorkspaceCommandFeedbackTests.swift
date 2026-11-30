import AppKit
import Assets
import DataEditing
import Document
import Editing
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkspaceCommandFeedbackTests: XCTestCase {
    func testTabAndBackTabKeepFormInputAndSceneNavigationSeparate() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let viewport = MetalViewport(session: session)
        session.startSelecting()
        let camera = session.camera.position
        func tab(_ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil,
                    characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: ViewportKey.tab))
        }
        for flags: NSEvent.ModifierFlags in [[], .shift] {
            XCTAssertFalse(viewport.handleWorkspaceKey(with: try tab(flags), editingText: true))
            XCTAssertFalse(session.input.prefersLook)
        }
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try tab(.shift)))
        XCTAssertFalse(session.input.prefersLook)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try tab()))
        XCTAssertTrue(session.input.prefersLook)
        session.showWorkspace(.data(DataEditorContext(target: .block, title: "Chest")))
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try tab()))
        XCTAssertNotNil(session.dataEditor)
        XCTAssertEqual(session.camera.position, camera)
        await session.shutdown()
    }

    func testSaveTargetsTheVisibleOwnerAndHasNoFormReview() async throws {
        let fixture = try PlayerSaveScenario(nested: false, rich: true)
        defer { fixture.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", fixture.world.appendingPathComponent("logs").path]))
        session.open(fixture.world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        await session.players.loadIfNeeded()
        await session.players.choose(fixture.player.id)
        session.players.text = try SNBT.encode(fixture.updated)
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
        XCTAssertEqual(EditorCommand.save.title(in: session), "Save world")
        let menu = ApplicationMenu(session: session)
        let file = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu)
        XCTAssertEqual(file.item(withTitle: "Save world")?.toolTip, EditorCommand.save.hint(in: editing))
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
        XCTAssertEqual(session.players.pendingProfiles.map(\.id), [fixture.player.id])
        XCTAssertTrue(session.players.hasUnsavedChanges)
        for x in 1...3 {
            _ = editing.objectModel.dataInput.install(.block(.init(x: x, y: 1, z: 1)), revision: editing.documentRevision, text: "{}", reload: false)
            editing.objectModel.dataInput.blockText = "{Custom: \(x)}"
        }
        XCTAssertEqual(editing.objectModel.dataInput.dirtyCount, 1)
        XCTAssertNil(file.item(withTitle: "Review changes…"))
        await session.players.choose(fixture.player.id)
        session.openPlayerDataEditor()
        XCTAssertEqual(session.dataEditor?.playerID, fixture.player.id)
        XCTAssertEqual(EditorCommand.save.title(in: session), "Save player")
        XCTAssertTrue(EditorCommand.save.hint(in: session).contains("this player's fields"))
        menu.refresh(file)
        let playerSave = try XCTUnwrap(file.item(withTitle: "Save player") as? CommandMenuItem)
        XCTAssertTrue(playerSave.validateMenuItem(playerSave))
        XCTAssertEqual(playerSave.toolTip, EditorCommand.save.hint(in: session))
        XCTAssertEqual(file.item(withTitle: "Save world")?.toolTip, EditorCommand.save.hint(in: editing))
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertFalse(session.players.hasUnsavedChanges, session.players.status)
        XCTAssertTrue(editing.objectModel.dataInput.pending.isEmpty)
        XCTAssertEqual(try PlayerStorage.list(fixture.world).first?.player, fixture.updated)
        await session.shutdown()
    }

    func testUndoRedoNamesFollowHistoryAndDoNotMoveTheCamera() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(1024, 2, 6))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for (x, label) in [(1, "Fill near"), (1001, "Fill far")] {
            let area = BlockSelection(.init(x: x, y: 0, z: 0), .init(x: x, y: 0, z: 0))
            editing.select(area)
            editing.perform { document, id in try await document.edit([RegionEdit(selection: area, state: .air)], label: label, id: id) }
            await editing.waitForAction()
        }
        session.camera.position = SIMD3(5000, 80, 5000)
        let camera = session.camera.position
        let menu = ApplicationMenu(session: session)
        XCTAssertEqual(EditorCommand.undo.title(in: session), "Undo Fill far")
        XCTAssertTrue(EditorCommand.undo.hint(in: session).contains("1 block"))
        let edit = try XCTUnwrap(menu.root.item(withTitle: "Edit")?.submenu)
        XCTAssertEqual(edit.items.first?.title, "Undo Fill far")
        let undo = try XCTUnwrap(edit.items.first as? CommandMenuItem)
        XCTAssertTrue(undo.validateMenuItem(undo))
        XCTAssertEqual(undo.toolTip, EditorCommand.undo.hint(in: session))
        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        XCTAssertEqual(EditorCommand.undo.title(in: session), "Undo Fill near")
        XCTAssertEqual(EditorCommand.redo.title(in: session), "Redo Fill far")
        XCTAssertTrue(editing.statusModel.message.hasPrefix("Undo Fill far · 1 block"))
        XCTAssertEqual(editing.selection?.lower.x, 1001)
        menu.refresh(edit)
        XCTAssertEqual(edit.items.first?.title, "Undo Fill near")
        let redo = try XCTUnwrap(edit.item(withTitle: "Redo Fill far") as? CommandMenuItem)
        XCTAssertTrue(redo.validateMenuItem(redo))
        XCTAssertEqual(redo.toolTip, EditorCommand.redo.hint(in: session))
        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        XCTAssertEqual(editing.selection?.lower.x, 1)
        XCTAssertEqual(EditorCommand.undo.title(in: session), "Undo")
        XCTAssertEqual(EditorCommand.redo.title(in: session), "Redo Fill near")
        EditorCommand.redo.perform(in: session)
        await editing.waitForAction()
        XCTAssertEqual(editing.selection?.lower.x, 1)
        XCTAssertEqual(EditorCommand.redo.title(in: session), "Redo Fill far")
        EditorCommand.redo.perform(in: session)
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.message.hasPrefix("Redo Fill far"))
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertEqual(EditorCommand.save.title(in: session), "Save structure")
        await session.shutdown()
    }
}
