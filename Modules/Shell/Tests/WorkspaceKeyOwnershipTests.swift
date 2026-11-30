import AppKit
import Document
import Editing
import Voxel
import XCTest

@testable import Shell

@MainActor final class WorkspaceKeyOwnershipTests: XCTestCase {
    private let keys: [UInt16] = [
        ViewportKey.tab, ViewportKey.escape, ViewportKey.map, ViewportKey.palette,
        ViewportKey.individual, ViewportKey.structure, ViewportKey.f, ViewportKey.console,
    ]

    func testEveryWorkspaceKeyAndRepeatBelongsToTheFocusedNativeText() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.retainClipboard(fixture.value)
        session.pasteClipboard()
        editing.setPlacementCoordinate(.x, to: 0)
        await editing.previewWork.wait()
        let viewport = MetalViewport(session: session)
        let preview = editing.previewHistoryState
        let selection = editing.selectionModel.snapshot
        let history = editing.editHistory.cursor
        let mode = session.editorMode
        for code in keys {
            for flags: NSEvent.ModifierFlags in [[], .shift, .control, .option, .command] {
                for repeated in [false, true] {
                    XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(code, flags: flags, repeated: repeated), editingText: true))
                }
            }
        }
        XCTAssertEqual(session.editorMode, mode)
        XCTAssertFalse(session.input.prefersLook)
        XCTAssertEqual(editing.previewHistoryState, preview)
        XCTAssertEqual(editing.selectionModel.snapshot, selection)
        XCTAssertEqual(editing.editHistory.cursor, history)
        await session.shutdown()
    }

    func testModifiedWorkspaceKeysAndKeyUpNeverBecomeSceneCommands() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.startSelecting()
        let editing = try XCTUnwrap(session.editing)
        let viewport = MetalViewport(session: session)
        let mode = session.editorMode
        let selection = editing.selectionModel.snapshot
        for code in keys {
            for flags: NSEvent.ModifierFlags in [.control, .option, .command, [.shift, .control], [.shift, .option], [.shift, .command]] {
                XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(code, flags: flags)))
            }
            XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(code, flags: .shift, type: .keyUp)))
        }
        XCTAssertEqual(session.editorMode, mode)
        XCTAssertFalse(session.input.prefersLook)
        XCTAssertEqual(editing.selectionModel.snapshot, selection)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testTheFlyShortcutStillWorksInTheSceneAndLeavesTheMapAlone() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let viewport = MetalViewport(session: session)
        session.startSelecting()
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.console, flags: .shift)))
        XCTAssertTrue(session.input.prefersLook)
        session.startSelecting()
        session.openMap(.top)
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.console, flags: .shift)))
        XCTAssertTrue(session.maps.shown)
        XCTAssertFalse(session.input.prefersLook)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.map)))
        XCTAssertTrue(session.showsScene)
        await session.shutdown()
    }

    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], repeated: Bool = false, type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: repeated, keyCode: code))
    }
}
