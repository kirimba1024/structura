import AppKit
import Concurrency
import Document
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Editing
@testable import Shell

@MainActor final class ImmediateReplacementFeedbackTests: XCTestCase {
    private let area = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 3, y: 0, z: 1))

    func testEmptyResultsAreNeutralAndChangingParametersRequiresAnotherReplace() async throws {
        for noMatch in [true, false] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let editing = try configured(fixture)
            let original = try Data(contentsOf: fixture.file)
            editing.materialModel.replaceAll = !noMatch
            editing.materialModel.replaceIdentifier = "minecraft:glass"
            editing.materialModel.replacement.blockIdentifier = noMatch ? "minecraft:dirt" : "minecraft:stone"
            editing.proposeReplacement()
            await editing.waitForAction()
            let result = try XCTUnwrap(editing.replacementResult)
            XCTAssertEqual(result.state, .unchanged)
            XCTAssertFalse(result.isFailure)
            XCTAssertTrue(result.message.contains("Adjust From, To, conditions or the selected area"))
            XCTAssertNil(editing.replacementFailure)
            XCTAssertFalse(editing.statusModel.isDirty)
            await assertDocumentEdits(editing, count: 0)
            editing.materialModel.replaceAll = true
            editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
            XCTAssertNil(editing.replacementResult)
            editing.refreshReplacement()
            XCTAssertFalse(editing.busy)
            await assertDocumentEdits(editing, count: 0)
            editing.proposeReplacement()
            await editing.waitForAction()
            XCTAssertTrue(try XCTUnwrap(editing.replacementResult).message.contains("Accepted in memory"))
            XCTAssertTrue(editing.statusModel.isDirty)
            await assertDocumentEdits(editing, count: 1)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            await fixture.session.shutdown()
        }
    }

    func testInvalidInputKeepsItsFailureOnlyUntilCorrectedAndUnrelatedErrorsDoNotBecomeReplacementResults() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try configured(fixture)
        editing.materialModel.replacement.filterExpression = "solid &"
        editing.proposeReplacement()
        XCTAssertTrue(try XCTUnwrap(editing.replacementResult).isFailure)
        XCTAssertNil(editing.replacementFailure)
        XCTAssertFalse(editing.busy)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        editing.materialModel.replacement.filterExpression = ""
        XCTAssertNil(editing.replacementResult)
        editing.refreshReplacement()
        XCTAssertNil(editing.replacementFailure)
        editing.proposeReplacement()
        await editing.waitForAction()
        XCTAssertTrue(try XCTUnwrap(editing.replacementResult).message.contains("Accepted in memory"))
        editing.perform { _, _ in throw WorldError.invalid("Unrelated edit refused") }
        await editing.waitForAction()
        XCTAssertNil(editing.replacementResult)
        XCTAssertNil(editing.replacementFailure)
        XCTAssertTrue(fixture.session.issues.issues.contains { $0.text.contains("Unrelated edit refused") })
        await fixture.session.shutdown()
    }

    func testDelayedAcceptanceCannotPublishAResultForNewParametersOrTakeSceneFocus() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try configured(fixture)
        let held = await holdCompute(editing)
        defer { held.gate.signal() }
        var focusChanges = 0
        fixture.session.focusScene = { focusChanges += 1 }
        editing.proposeReplacement()
        XCTAssertEqual(editing.replacementResult?.state, .preparing)
        editing.materialModel.replacement.blockIdentifier = "minecraft:glass"
        XCTAssertNil(editing.replacementResult)
        editing.refreshReplacement()
        held.gate.signal()
        _ = try await held.task.value
        await editing.waitForAction()
        XCTAssertNil(editing.replacementResult)
        await assertDocumentEdits(editing, count: 1)
        let value = try await editing.document.readSelection(area)
        XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)].name == "minecraft:dirt" })
        editing.proposeReplacement()
        await editing.waitForAction()
        XCTAssertTrue(try XCTUnwrap(editing.replacementResult).message.contains("Accepted in memory"))
        await assertDocumentEdits(editing, count: 2)
        XCTAssertEqual(focusChanges, 0)
        editing.select(BlockSelection(.init(x: 6, y: 0, z: 1), .init(x: 7, y: 0, z: 1)))
        XCTAssertNil(editing.replacementResult)
        await fixture.session.shutdown()
    }

    func testFormShowsPreparationCancellationAndAcceptanceWithoutMovingReplaceOrWritingTheSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try configured(fixture)
        let source = try Data(contentsOf: fixture.file)
        let session = fixture.session
        session.openReplacement()
        let host = NSHostingView(
            rootView: ReplaceSelectionPanel(session: session, editing: editing, maximumHeight: 900)
                .frame(width: Appearance.panelWidth, height: 900, alignment: .topLeading))
        host.frame.size = CGSize(width: Appearance.panelWidth, height: 900)
        await waitForLayout(host)
        let initial = try frame(of: "Replace selected blocks\n", in: host)
        let issues = session.issues.issues.count
        let held = await holdCompute(editing)
        defer { held.gate.signal() }
        editing.proposeReplacement()
        await waitForLayout(host, when: { self.hint("Replacement result\nReplacing selected blocks…", in: host) != nil })
        XCTAssertEqual(try frame(of: "Replace selected blocks\n", in: host), initial)
        let operation = try XCTUnwrap(editing.operations.active?.id)
        _ = await editing.operations.cancel(operation)
        held.gate.signal()
        _ = try await held.task.value
        await editing.waitForAction()
        XCTAssertEqual(editing.replacementResult?.state, .cancelled)
        XCTAssertEqual(session.issues.issues.count, issues)
        XCTAssertFalse(editing.statusModel.isDirty)
        await waitForLayout(host, when: { self.hint("Replacement result\nReplacement cancelled.", in: host) != nil })
        XCTAssertEqual(try frame(of: "Replace selected blocks\n", in: host), initial)
        editing.proposeReplacement()
        await editing.waitForAction()
        await waitForLayout(host, when: { self.hint("Replacement result\n", in: host)?.accessibilityHelp()?.contains("Accepted in memory") == true })
        XCTAssertEqual(try frame(of: "Replace selected blocks\n", in: host), initial)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    private func configured(_ fixture: EditorFeedbackFixture) throws -> EditingSession {
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(true)
        editing.select(area)
        editing.materialModel.replaceAll = true
        editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
        return editing
    }

    private func assertDocumentEdits(_ editing: EditingSession, count: Int, file: StaticString = #filePath, line: UInt = #line) async {
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, count, file: file, line: line)
    }

    private func holdCompute(_ editing: EditingSession) async -> (gate: DispatchSemaphore, task: Task<Bool, Error>) {
        let pool = await editing.document.compute
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Document computation held")
        let task = Task {
            try await pool.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        return (gate, task)
    }

    private func hint(_ prefix: String, in view: NSView) -> HoverHintTarget? {
        if let target = view as? HoverHintTarget, target.accessibilityHelp()?.hasPrefix(prefix) == true { return target }
        return view.subviews.lazy.compactMap { self.hint(prefix, in: $0) }.first
    }

    private func frame(of prefix: String, in host: NSView) throws -> CGRect {
        let target = try XCTUnwrap(hint(prefix, in: host))
        return target.convert(target.bounds, to: host)
    }
}
