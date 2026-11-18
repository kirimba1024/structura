import Document
import Editing
import Foundation
import Meshing
import WorldModel
import XCTest

@testable import Shell

@MainActor final class OperationIssueTests: XCTestCase {
    func testRejectedEditKeepsItsOriginalActionAndSelectionInIssuesAndJournal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-operation-issue-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = IssueLog(directory: directory)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/rejected-edit")) { _ in throw WorldError.notGenerated }
        let editing = EditingSession(document: document) { _ in XCTFail("A rejected edit was delivered") }
        let area = BlockSelection(.init(x: -17, y: 4, z: 31), .init(x: -16, y: 5, z: 32))
        editing.select(area)
        editing.issues = log
        let gate = ExecutionGate()
        editing.perform(label: "Fill") { document, id in
            await gate.wait()
            return try await document.fill(area, with: .air, id: id)
        }
        editing.selectionModel.selected = EditingSelectionState(a: .zero, b: .init(x: 1, y: 1, z: 1))
        await gate.release()
        await editing.waitForAction()
        let expected = "Fill · selection (-17, 4, 31) to (-16, 5, 32): Chunk is not fully generated"
        XCTAssertEqual(log.issues.map(\.text), [expected])
        XCTAssertEqual(editing.statusModel.actionError, expected, editing.statusModel.message)
        let presentation = await document.presentation()
        XCTAssertEqual(presentation.status.revision, 0)
        XCTAssertFalse(presentation.status.isDirty)
        XCTAssertTrue(presentation.history.entries.isEmpty)
        await log.journal?.waitUntilIdle()
        let rows = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"), encoding: .utf8).split(separator: "\n")
            .map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String]) }
        let issue = try XCTUnwrap(rows.first { $0["kind"] == "issue" })
        let action = try XCTUnwrap(rows.first { $0["kind"] == "action" && $0["status"] == "Failed" })
        XCTAssertEqual(issue["text"], expected)
        XCTAssertEqual(issue["code"], "operation.rejected")
        XCTAssertNotNil(issue["operation_id"].flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(issue["operation_id"], action["operation_id"])
        XCTAssertEqual(action["label"], "Fill")
        await editing.finish()
    }

    func testRejectedPreparationUsesItsExplicitRegionAndKeepsTheOperationID() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-preparation-issue-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = IssueLog(directory: directory)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/rejected-copy")) { _ in throw WorldError.notGenerated }
        let editing = EditingSession(document: document) { _ in XCTFail("Copy changed the document") }
        editing.select(BlockSelection(.zero, .init(x: 1, y: 1, z: 1)))
        editing.issues = log
        let area = BlockSelection(.init(x: 32, y: -4, z: -17), .init(x: 33, y: -3, z: -16))
        editing.prepareClipboard("Copy", region: area, work: { value, _ in value }) { _ in XCTFail("Unreadable blocks were copied") }
        await editing.waitForAction()
        editing.updateRotationAxes()
        await editing.rotationWork.wait()
        let expected = "Copy · selection (32, -4, -17) to (33, -3, -16): Chunk is not fully generated"
        XCTAssertEqual(log.issues.map(\.text), [expected])
        XCTAssertEqual(editing.statusModel.actionError, expected, editing.statusModel.message)
        await log.journal?.waitUntilIdle()
        let rows = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"), encoding: .utf8).split(separator: "\n")
            .map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String]) }
        let issue = try XCTUnwrap(rows.first { $0["kind"] == "issue" })
        XCTAssertNotNil(issue["operation_id"].flatMap(UUID.init(uuidString:)))
        let presentation = await document.presentation()
        XCTAssertFalse(presentation.status.isDirty)
        XCTAssertTrue(presentation.history.entries.isEmpty)
        await editing.finish()
    }

    func testCancelledPreparationDoesNotBecomeAnIssue() async {
        let log = IssueLog(directory: nil, mode: .off)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cancelled-preparation")) { _ in nil }
        let editing = EditingSession(document: document) { _ in XCTFail("Preparation changed the document") }
        editing.issues = log
        editing.prepareAction("Copy", work: { _, _ -> Int in throw CancellationError() }) { _ in XCTFail("Cancelled preparation was delivered") }
        await editing.waitForAction()
        XCTAssertTrue(log.issues.isEmpty)
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertEqual(editing.statusModel.message, "Copy cancelled")
        await editing.finish()
    }

    func testPressAndReleaseWithoutDraggingDoNotStartMoveReads() async {
        let reads = MoveReadCount()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/press-without-drag")) { _ in
            await reads.record()
            return nil
        }
        let editing = EditingSession(document: document) { _ in XCTFail("A click changed the document") }
        let issues = IssueLog(directory: nil, mode: .off)
        editing.issues = issues
        let drag = EntityDragSession()
        drag.begin(BlockRay(origin: SIMD3(1.5, 5, 1.5), direction: SIMD3(0, -1, 0)), editing: editing)
        drag.release()
        await drag.waitUntilIdle()
        let count = await reads.value
        XCTAssertEqual(count, 0)
        XCTAssertTrue(issues.issues.isEmpty)
        XCTAssertFalse(drag.isActive)
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    func testMoveReadFailuresAreVisibleButCancelledAndAbandonedInputStayQuiet() async {
        for mode in 0..<3 {
            let gate = ExecutionGate()
            let started = expectation(description: "Move ray started")
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/move-read-\(mode)")) { _ in
                started.fulfill()
                await gate.wait()
                if mode == 1 { throw CancellationError() }
                throw WorldError.invalid("Unreadable move column")
            }
            let editing = EditingSession(document: document) { _ in XCTFail("Rejected move changed the document") }
            let issues = IssueLog(directory: nil, mode: .off)
            editing.issues = issues
            let drag = EntityDragSession()
            let ray = BlockRay(origin: SIMD3(1.5, 5, 1.5), direction: SIMD3(0, -1, 0))
            drag.begin(ray, editing: editing)
            drag.move(ray)
            await fulfillment(of: [started], timeout: 5)
            if mode == 2 { editing.restorePointerTool(.paint) }
            await gate.release()
            await drag.waitUntilIdle()
            if mode == 0 {
                let expected = "Unable to start moving selection: Unreadable move column"
                XCTAssertEqual(editing.statusModel.actionError, expected)
                XCTAssertEqual(issues.issues.map(\.text), [expected])
            } else {
                XCTAssertNil(editing.statusModel.actionError)
                XCTAssertTrue(issues.issues.isEmpty)
            }
            let state = await document.presentation()
            XCTAssertFalse(state.status.isDirty)
            XCTAssertTrue(state.history.entries.isEmpty)
            drag.cancel()
            await editing.finish()
        }
    }
}

private actor MoveReadCount {
    var value = 0
    func record() { value += 1 }
}
