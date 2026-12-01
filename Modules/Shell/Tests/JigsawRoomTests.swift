import AppKit
import Document
import Editing
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawRoomTests: XCTestCase {
    func testEmptyViewerAndStaleMenusCannotUndoOrSaveTheUnderlyingWorld() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let bytes = try Data(contentsOf: fixture.file)
        editing.perform { document, id in try await document.fill(.init(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: id) }
        await editing.waitForAction()
        let before = await editing.document.snapshot()
        let menus = ApplicationMenu(session: root)
        let edit = try XCTUnwrap(menus.root.item(withTitle: "Edit")?.submenu)
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        menus.refresh(edit)
        menus.refresh(file)
        let undo = try XCTUnwrap(edit.items.first { $0.title.hasPrefix("Undo") })
        let save = try XCTUnwrap(file.items.first { $0.title.hasPrefix("Save") })
        root.showJigsaw()
        XCTAssertNil(root.workshop.activeEditor)
        for item in [undo, save] {
            XCTAssertFalse(try XCTUnwrap(item.target as? NSMenuItemValidation).validateMenuItem(item))
            _ = item.target?.perform(try XCTUnwrap(item.action), with: item)
        }
        for command in EditorCommand.allCases {
            command.perform(in: root)
            XCTAssertFalse(command.enabled(in: root))
        }
        await editing.waitForAction()
        await editing.waitForAcceptedWrites()
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        menus.refresh(file)
        XCTAssertEqual(file.item(withTitle: "Open…")?.keyEquivalent, "o")
        XCTAssertNil(file.item(withTitle: "Save jigsaw project"))
        XCTAssertNil(file.item(withTitle: "New jigsaw project…"))
        XCTAssertNil(file.item(withTitle: "Export datapack…"))
        root.workshop.returnToDocument()
        XCTAssertTrue(EditorCommand.undo.enabled(in: root))
        await root.shutdown()
    }

    func testViewerKeepsAnIndependentIsolateAndReturnsWithoutCreatingAnEditDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        try await root.workshop.create(fixture.value, to: fixture.root.appendingPathComponent("Unsaved.nbt"))
        let isolated = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(isolated.editing)
        let before = await editing.document.snapshot()
        let history = await editing.document.history()
        isolated.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let scene = try XCTUnwrap(root.workshop.activeEditor)
        XCTAssertTrue(scene.isJigsawAssembly)
        XCTAssertNil(scene.editing)
        XCTAssertTrue(root.workshop.jigsawReturnDocument === isolated)
        let pack = root.application.jigsaw.project
        for _ in 0..<3 {
            root.workshop.returnToDocument()
            XCTAssertTrue(root.workshop.activeEditor === isolated)
            isolated.showJigsaw()
            XCTAssertTrue(root.workshop.activeEditor === scene)
            XCTAssertNil(scene.editing)
        }
        XCTAssertEqual(root.workshop.documents.count, 2)
        root.application.jigsaw.selectedInstance = "hall"
        scene.escapeWorkspace()
        XCTAssertTrue(root.workshop.isJigsawRoom)
        XCTAssertNil(root.application.jigsaw.selectedInstance)
        scene.escapeWorkspace()
        XCTAssertTrue(root.workshop.activeEditor === scene)
        scene.showIsolate()
        XCTAssertTrue(root.workshop.activeEditor === isolated)
        XCTAssertEqual(root.application.jigsaw.project, pack)
        let after = await editing.document.snapshot()
        let afterHistory = await editing.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(afterHistory, history)
        await root.shutdown()
    }

    func testLeavingBeforeAQueuedOpenStartsKeepsThePreviousPackAndDoesNotReopenTheViewer() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let scene = try XCTUnwrap(root.workshop.activeEditor)
        let workspace = root.application.jigsaw
        let identity = workspace.identifier
        workspace.selectedInstance = "hall"
        root.openJigsawExample()
        let pending = root.application.jigsawCommandTask
        root.workshop.returnToDocument()
        await pending?.value
        await workspace.waitUntilIdle()
        XCTAssertEqual(workspace.identifier, identity)
        XCTAssertEqual(workspace.selectedInstance, "hall")
        XCTAssertFalse(root.workshop.isJigsawRoom)
        XCTAssertNil(root.workshop.activeEditor)
        root.showJigsaw()
        XCTAssertTrue(root.workshop.activeEditor === scene)
        await root.shutdown()
    }
}
