import Document
import Editing
import Formats
import Synchronization
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EntityRefreshTests: XCTestCase {
    func testReadFailureKeepsTheSelectedEntityAndReportsTheActualCause() async throws {
        let selected = try entity(1)
        let point = try EntityTree.block(selected.data)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-refresh-failure")) { _ in
            throw WorldError.invalid("Unreadable selected entity chunk")
        }
        let issues = IssueLog(directory: nil)
        let editing = EditingSession(document: document) { _ in }
        editing.issues = issues
        editing.assignSelection(a: point, b: point, entity: selected)
        await editing.refreshStatus()
        XCTAssertEqual(editing.selectedEntity, selected)
        XCTAssertTrue(editing.statusModel.actionError?.contains("Unreadable selected entity chunk") == true)
        XCTAssertTrue(issues.issues.contains { $0.text.contains("Unreadable selected entity chunk") })
        await editing.finish()
    }

    func testCancellationKeepsTheSelectionWithoutReportingAnError() async throws {
        let selected = try entity(1)
        let point = try EntityTree.block(selected.data)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-refresh-cancelled")) { _ in throw CancellationError() }
        let issues = IssueLog(directory: nil)
        let editing = EditingSession(document: document) { _ in }
        editing.issues = issues
        editing.assignSelection(a: point, b: point, entity: selected)
        await editing.refreshStatus()
        XCTAssertEqual(editing.selectedEntity, selected)
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertTrue(issues.issues.isEmpty)
        await editing.finish()
    }

    func testConfirmedAbsenceClearsTheSelectionAndCurrentDataUpdatesIt() async throws {
        for kind in 0..<3 {
            let selected = try entity(1)
            let updated = try entity(1, x: 3.5)
            let point = try EntityTree.block(selected.data)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-refresh-result")) { address in
                if kind == 0 { return nil }
                return DocumentSource(
                    column: ChunkColumn(
                        address: address, dataVersion: 3955, sections: [:], sourceBytes: 0,
                        fingerprint: 0, entities: kind == 1 ? [] : [updated]), digest: Data([1]))
            }
            let issues = IssueLog(directory: nil)
            let editing = EditingSession(document: document) { _ in }
            editing.issues = issues
            editing.assignSelection(a: point, b: point, entity: selected)
            await editing.refreshStatus()
            XCTAssertEqual(editing.selectedEntity, kind == 2 ? updated : nil)
            XCTAssertNil(editing.statusModel.actionError)
            XCTAssertTrue(issues.issues.isEmpty)
            await editing.finish()
        }
    }

    func testReturningToARejectsAnEarlierRefreshSuccessAndFailure() async throws {
        for fails in [false, true] {
            let selected = try entity(1)
            let other = try entity(2)
            let point = try EntityTree.block(selected.data)
            let began = expectation(description: "Entity refresh held")
            let gate = EntityRefreshGate()
            let started = Mutex(false)
            defer { Task { await gate.release() } }
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-refresh-return")) { address in
                if started.withLock({ value in
                    if value { return false }
                    value = true
                    return true
                }) {
                    began.fulfill()
                }
                await gate.wait()
                if fails { throw WorldError.invalid("Retired selected entity read") }
                return DocumentSource(
                    column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
            }
            let issues = IssueLog(directory: nil)
            let editing = EditingSession(document: document) { _ in }
            editing.issues = issues
            editing.assignSelection(a: point, b: point, entity: selected)
            let reading = Task { await editing.refreshStatus() }
            await fulfillment(of: [began], timeout: 5)
            editing.assignSelection(a: point, b: point, entity: other)
            editing.assignSelection(a: point, b: point, entity: selected)
            editing.statusModel.message = "Current target A"
            await gate.release()
            await reading.value
            XCTAssertEqual(editing.selectedEntity, selected)
            XCTAssertEqual(editing.statusModel.message, "Current target A")
            XCTAssertNil(editing.statusModel.actionError)
            XCTAssertTrue(issues.issues.isEmpty)
            await editing.finish()
        }
    }

    private func entity(_ id: Int32, x: Double = 1.5) throws -> WorldEntity {
        let data: NBT = .compound([
            "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, id]),
            "Pos": .list(type: 6, [.double(x), .double(2), .double(1.5)]),
        ])
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
    }
}

private actor EntityRefreshGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    func wait() async { if !released { await withCheckedContinuation { waiters.append($0) } } }
    func release() {
        released = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}
