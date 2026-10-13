import Document
@testable import Editing
import WorldModel
import XCTest
@testable import Shell

@MainActor final class CommandAvailabilityTests: XCTestCase {
    private func editor() -> EditingSession {
        let document = WorldDocument(world: URL(fileURLWithPath: "/private/tmp/structura-command-availability")) { _ in nil }
        return EditingSession(document: document) { _ in }
    }

    func testInitialDisabledCommandsExplainTheMissingPrerequisite() async {
        let editing = editor()
        for command in EditorCommand.allCases { XCTAssertEqual(command.disabledReason(in: nil as EditingSession?),"Open a world or structure first") }
        XCTAssertEqual(EditorCommand.undo.disabledReason(in: editing),"There is nothing to undo")
        XCTAssertEqual(EditorCommand.redo.disabledReason(in: editing),"There is nothing to redo")
        XCTAssertEqual(EditorCommand.apply.disabledReason(in: editing),"Prepare a preview first")
        XCTAssertEqual(EditorCommand.delete.disabledReason(in: editing),"Select blocks first")
        XCTAssertTrue(EditorCommand.save.enabled(in: editing)); XCTAssertNil(EditorCommand.save.disabledReason(in: editing))
        await editing.finish()
    }

    func testBusyEditExplainsSaveAndKeepsCancelAvailable() async {
        let editing = editor(),gate = CommandAvailabilityGate()
        editing.operations.start(kind: .preparation,work: { _,_ in await gate.wait() }) { _ in }
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        XCTAssertEqual(EditorCommand.save.disabledReason(in: editing),"Wait for the current edit to finish")
        XCTAssertTrue(EditorCommand.cancel.enabled(in: editing)); XCTAssertNil(EditorCommand.cancel.disabledReason(in: editing))
        await gate.release(); await editing.waitForAction(); await editing.finish()
    }

    func testAFileOperationOnlyBlocksSaveAndKeepsThePreparedApplyAvailable() async throws {
        let editing = editor(),gate = CommandAvailabilityGate()
        editing.choose(.zero,extending: false)
        editing.materialModel.blockIdentifier = "minecraft:stone"; editing.propose(erase: false)
        XCTAssertTrue(EditorCommand.apply.enabled(in: editing))
        editing.fileAction("Testing file availability") { await gate.wait() }
        XCTAssertTrue(editing.fileBusy)
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        XCTAssertEqual(EditorCommand.save.disabledReason(in: editing),"Wait for the current file operation to finish")
        XCTAssertFalse(editing.canClearHistory)
        XCTAssertEqual(editing.historyClearRestriction,"Wait for the current file operation to finish")
        XCTAssertTrue(EditorCommand.apply.enabled(in: editing)); XCTAssertNil(EditorCommand.apply.disabledReason(in: editing))
        await gate.release(); await editing.waitForAcceptedWrites(); await editing.finish()
    }
}

private actor CommandAvailabilityGate {
    private var open = false
    private var waiter: CheckedContinuation<Void,Never>?
    func wait() async { if !open { await withCheckedContinuation { waiter = $0 } } }
    func release() { open = true; waiter?.resume(); waiter = nil }
}
