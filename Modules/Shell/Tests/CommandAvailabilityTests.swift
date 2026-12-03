import AppKit
import Document
import Formats
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Shell

@MainActor final class CommandAvailabilityTests: XCTestCase {
    func testObjectFieldsMustBeAppliedBeforeSavingTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        XCTAssertEqual(EditorCommand.save.disabledReason(in: session), "All changes are saved")
        let context = try XCTUnwrap(session.activeDataContext)
        XCTAssertTrue(context.identity(in: session).detail.contains("X 5 · Y 1 · Z 5"))
        var root = try SNBT.decode(editing.objectModel.objectNBT)
        root = try NBTPath("CustomChest").replacing(in: root, with: .long(123))
        editing.objectModel.objectNBT = try SNBT.encode(root)
        let original = try Data(contentsOf: fixture.file)
        XCTAssertFalse(EditorCommand.save.enabled(in: session))
        EditorCommand.save.perform(in: session)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        let gate = CommandAvailabilityGate()
        XCTAssertTrue(session.dataWork.accept { _ in await gate.wait() })
        XCTAssertEqual(EditorCommand.cancel.disabledReason(in: session), "Wait for the current data operation to finish")
        EditorCommand.cancel.perform(in: session)
        XCTAssertTrue(context.draft(in: editing)?.isDirty == true)
        await gate.release()
        await session.waitForDataAcceptance()
        XCTAssertTrue(EditorCommand.cancel.enabled(in: session))
        XCTAssertTrue(EditorCommand.apply.enabled(in: session))
        XCTAssertEqual(EditorCommand.apply.title(in: session), "Apply")
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        await editing.waitForDataChange()
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        XCTAssertTrue(EditorCommand.save.enabled(in: session))
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(EditorCommand.save.disabledReason(in: session), "All changes are saved")
        await session.shutdown()
    }

    private func editor() -> EditingSession {
        let document = WorldDocument(world: URL(fileURLWithPath: "/private/tmp/structura-command-availability")) { _ in nil }
        return EditingSession(document: document) { _ in }
    }

    func testInitialDisabledCommandsExplainTheMissingPrerequisite() async {
        let editing = editor()
        for command in EditorCommand.allCases { XCTAssertEqual(command.disabledReason(in: nil as EditingSession?), "Open a world or structure first") }
        XCTAssertEqual(EditorCommand.undo.disabledReason(in: editing), "There is nothing to undo")
        XCTAssertEqual(EditorCommand.redo.disabledReason(in: editing), "There is nothing to redo")
        XCTAssertEqual(EditorCommand.apply.disabledReason(in: editing), "Prepare a preview first")
        XCTAssertEqual(EditorCommand.delete.disabledReason(in: editing), "Select blocks or entities first")
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        XCTAssertEqual(EditorCommand.save.disabledReason(in: editing), "All changes are saved")
        await editing.finish()
    }

    func testBusyEditExplainsSaveAndKeepsCancelAvailable() async {
        let editing = editor()
        let gate = CommandAvailabilityGate()
        editing.operations.start(kind: .preparation, work: { _, _ in await gate.wait() }) { _ in }
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        XCTAssertEqual(EditorCommand.save.disabledReason(in: editing), "Wait for the current edit to finish")
        XCTAssertTrue(EditorCommand.cancel.enabled(in: editing))
        XCTAssertNil(EditorCommand.cancel.disabledReason(in: editing))
        await gate.release()
        await editing.waitForAction()
        await editing.finish()
    }

    func testRetainedActionsCannotChangeAPreviewAfterTheEditorRetires() async throws {
        let editing = editor()
        editing.choose(.zero, extending: false)
        editing.materialModel.blockIdentifier = "minecraft:stone"
        editing.propose(erase: false)
        editing.retire()
        for command in EditorCommand.allCases {
            XCTAssertFalse(command.enabled(in: editing))
            XCTAssertEqual(command.disabledReason(in: editing), "This document is no longer active")
            command.perform(in: editing)
        }
        XCTAssertNotNil(editing.preview)
        XCTAssertFalse(editing.fileBusy)
        let state = await editing.document.status()
        XCTAssertEqual(state.revision, 0)
        await editing.finish()
    }

    func testAFileOperationOnlyBlocksSaveAndKeepsThePreparedApplyAvailable() async throws {
        let editing = editor()
        let gate = CommandAvailabilityGate()
        editing.choose(.zero, extending: false)
        editing.materialModel.blockIdentifier = "minecraft:stone"
        editing.propose(erase: false)
        XCTAssertTrue(EditorCommand.apply.enabled(in: editing))
        editing.fileAction("Testing file availability") { await gate.wait() }
        XCTAssertTrue(editing.fileBusy)
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        XCTAssertEqual(EditorCommand.save.disabledReason(in: editing), "Wait for the current file operation to finish")
        XCTAssertFalse(editing.canClearHistory)
        XCTAssertEqual(editing.historyClearRestriction, "Wait for the current file operation to finish")
        XCTAssertTrue(EditorCommand.apply.enabled(in: editing))
        XCTAssertNil(EditorCommand.apply.disabledReason(in: editing))
        await gate.release()
        await editing.waitForAcceptedWrites()
        await editing.finish()
    }

    func testNativeMainCommandsExplainTheirMissingDocument() async throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        let menu = ApplicationMenu(session: session)
        for (section, title) in [("File", "Save"), ("Edit", "Undo"), ("Edit", "Redo"), ("Edit", "Delete selection")] {
            let item = try XCTUnwrap(menu.root.item(withTitle: section)?.submenu?.item(withTitle: title))
            let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
            XCTAssertFalse(validator.validateMenuItem(item))
            XCTAssertEqual(item.toolTip, "Open a world or structure first")
        }
        await session.shutdown()
    }

    func testToolsMenuReturnsFromFlyToPaintWithItsPendingPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let edit = RegionEdit(selection: BlockSelection(point, point), state: BlockState(name: "minecraft:glass", properties: [:]))
        XCTAssertTrue(editing.submit(.edit(edit), immediately: false))
        await editing.waitForAction()
        let preview = editing.previewHistoryID
        session.startLooking()
        XCTAssertTrue(session.isFlying)
        let menu = ApplicationMenu(session: session)
        let tools = try XCTUnwrap(menu.root.item(withTitle: "Tools")?.submenu)
        let paint = try XCTUnwrap(tools.item(withTitle: "Paint"))
        XCTAssertNil(WorkspaceToolCommand.pointer(.paint).disabledReason(in: session))
        XCTAssertTrue(try XCTUnwrap(paint.target as? NSMenuItemValidation).validateMenuItem(paint))
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(paint.action), to: paint.target, from: paint))
        XCTAssertFalse(session.isFlying)
        XCTAssertEqual(session.selectedPointerTool, .paint)
        XCTAssertEqual(editing.previewHistoryID, preview)
        XCTAssertNotNil(editing.preview)
        await session.shutdown()
    }

    func testNativeMenuKeepsItsHintAndRestoresItAfterADisabledReason() throws {
        let application = NSApplication.shared
        var allowed = true
        var performed = 0
        let hint = "Undo Fill · ⌘Z\nReverse the accepted block edit."
        let item = CommandMenuItem(
            title: "Undo Fill", key: "z", hint: hint,
            availability: { (allowed, allowed ? nil : "Wait for the edit to finish") }, action: { performed += 1 })
        XCTAssertEqual(item.toolTip, hint)
        for _ in 0..<3 {
            XCTAssertTrue(item.validateMenuItem(item))
            XCTAssertEqual(item.toolTip, hint)
        }
        allowed = false
        XCTAssertFalse(item.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "Wait for the edit to finish")
        XCTAssertTrue(application.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(performed, 0)
        allowed = true
        XCTAssertTrue(item.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, hint)
        XCTAssertTrue(application.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(performed, 1)
    }

    func testNativeSaveReasonTracksAFileOperationAndClearsWhenItBecomesAvailable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let menu = ApplicationMenu(session: session)
        let gate = CommandAvailabilityGate()
        let item = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu?.item(withTitle: EditorCommand.save.title(in: session)))
        let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
        XCTAssertFalse(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "All changes are saved")
        editing.fileAction("Testing menu availability") { await gate.wait() }
        XCTAssertFalse(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "Wait for the current file operation to finish")
        await gate.release()
        await editing.waitForAcceptedWrites()
        XCTAssertFalse(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "All changes are saved")
        session.open(fixture.file)
        XCTAssertFalse(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "Wait for the document to finish opening")
        await session.waitForOpening()
        XCTAssertFalse(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "The active document changed; reopen this menu")
        await session.shutdown()
    }

    func testNativeCommandsCannotEditWhileTheExitDecisionIsOpen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let menu = ApplicationMenu(session: session)
        let item = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu?.item(withTitle: EditorCommand.save.title(in: session)))
        let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
        XCTAssertFalse(validator.validateMenuItem(item))
        session.exit.request()
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertFalse(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "Finish the pending close or save decision first")
        if let action = item.action { _ = item.target?.perform(action, with: item) }
        XCTAssertFalse(editing.fileBusy)
        session.exit.continueEditing()
        XCTAssertFalse(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "All changes are saved")
        await session.shutdown()
    }

    func testNativeMenusCannotReplaceAnOpenDialog() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let menu = ApplicationMenu(session: session)
        let help = try XCTUnwrap(menu.root.item(withTitle: "Help")?.submenu)
        let items = try [XCTUnwrap(help.item(withTitle: "Controls and keys…")), XCTUnwrap(help.item(withTitle: "Issues…"))]
        for sheet in [WorkspaceSheet.exit, .players, .controls] {
            session.sheet = sheet
            for item in items {
                let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
                XCTAssertFalse(validator.validateMenuItem(item))
                XCTAssertNotNil(item.toolTip)
                let target = try XCTUnwrap(item.target as? NSObject)
                let action = try XCTUnwrap(item.action)
                _ = target.perform(action, with: item)
                XCTAssertEqual(session.sheet, sheet)
            }
        }
        session.sheet = nil
        let item = items[0]
        let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
        XCTAssertTrue(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "Controls and keys…")
        let target = try XCTUnwrap(item.target as? NSObject)
        let action = try XCTUnwrap(item.action)
        _ = target.perform(action, with: item)
        XCTAssertEqual(session.sheet, .controls)
        session.sheet = nil
        await session.shutdown()
    }
}

private actor CommandAvailabilityGate {
    private var open = false
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async { if !open { await withCheckedContinuation { waiter = $0 } } }
    func release() {
        open = true
        waiter?.resume()
        waiter = nil
    }
}
