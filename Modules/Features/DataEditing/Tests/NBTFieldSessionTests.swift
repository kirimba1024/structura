import Concurrency
import DataEditing
import Document
import Formats
import WorldModel
import XCTest

@testable import Concurrency

@MainActor final class NBTFieldSessionTests: XCTestCase {
    func testEmptySearchKeepsTheWholeTypedRootAndSearchStaysWithinItsSection() async throws {
        let worker = WorkPool(name: "Large native fields", count: 1)
        let children = NBTCompound(Dictionary(uniqueKeysWithValues: (0..<6001).map { ("Needle\($0)", NBT.long(Int64($0))) }))
        let root: NBT = .compound(["Scope": .compound(children), "OutsideNeedle": .long(42), "Empty": .list(type: 4, [])])
        let text = try SNBT.encode(root)
        let roots = NBTRootSession()
        _ = try await roots.read(text, worker: worker)
        roots.remember(root, text: text, replacing: text)
        let fields = NBTFieldSession(worker: worker, roots: roots)
        let paths: [[NBTPath.Component]] = [[.key("Scope")]]
        await fields.refresh(text, search: "", paths: paths)
        XCTAssertTrue(fields.rows.isEmpty)
        guard case .compound(let published)? = fields.root?["Scope"] else { return XCTFail("Section root") }
        XCTAssertEqual(published.count, 6001)
        XCTAssertEqual(fields.root?["Empty"], .list(type: 4, []))
        let revision = fields.rootID
        await fields.refresh(text, search: "Needle", paths: paths)
        XCTAssertEqual(fields.rows.count, 200)
        XCTAssertTrue(fields.rows.allSatisfy { $0.path.first == .key("Scope") })
        await fields.refresh(text, search: "Needle6000", paths: paths)
        XCTAssertEqual(fields.rows.map(\.path), [[.key("Scope"), .key("Needle6000")]])
        await fields.refresh(text, search: "OutsideNeedle", paths: paths)
        XCTAssertTrue(fields.rows.isEmpty)
        await fields.refresh(text, search: "", paths: paths)
        XCTAssertTrue(fields.rows.isEmpty)
        XCTAssertEqual(fields.rootID, revision)
    }

    func testPendingTreeFieldIsAcceptedWithExactTypesAndReusesItsTypedSession() async throws {
        let worker = WorkPool(name: "Typed tree draft", count: 1)
        let input = NBTTreeInput()
        let fields = input.fieldSession(worker: worker)
        XCTAssertTrue(fields === input.fieldSession(worker: worker))
        var text = #"{Health:20f,"mod:keep":9007199254740993L}"#
        await fields.refresh(text, search: "")
        input.choose(NBTOutline.row(.float(20), path: [.key("Health")]), value: .float(20), source: text)
        input.field?.draft = "7"
        XCTAssertTrue(input.hasChanges)
        try await input.acceptAll(worker: worker, current: { text }, accept: { text = $0 })
        XCTAssertFalse(input.hasChanges)
        XCTAssertEqual(input.field?.source, text)
        await fields.refresh(text, search: "")
        XCTAssertEqual(fields.root?["Health"], .float(7))
        XCTAssertEqual(fields.root?["mod:keep"], .long(9_007_199_254_740_993))
    }

    func testInvalidAndConflictingFieldInputsRemainPending() async throws {
        let worker = WorkPool(name: "Invalid tree draft", count: 1)
        let input = NBTTreeInput()
        let original = "{Health:20f}"
        var text = original
        input.choose(NBTOutline.row(.float(20), path: [.key("Health")]), value: .float(20), source: text)
        input.field?.draft = "invalid"
        do {
            try await input.acceptAll(worker: worker, current: { text }, accept: { text = $0 })
            XCTFail("Invalid input was accepted")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertEqual(text, original)
        XCTAssertEqual(input.field?.draft, "invalid")
        input.field?.draft = "7"
        text = "{Health:9f}"
        do {
            try await input.acceptAll(worker: worker, current: { text }, accept: { text = $0 })
            XCTFail("A field replaced newer Raw NBT")
        } catch { XCTAssertTrue(error.localizedDescription.contains("input is kept")) }
        XCTAssertEqual(text, "{Health:9f}")
        XCTAssertEqual(input.field?.draft, "7")
        XCTAssertTrue(input.hasChanges)
    }

    func testTreeInputParticipatesInDraftHistoryAndRejectsAnOlderDiscard() throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(BlockPosition(x: 1, y: 2, z: 3))
        let text = "{value:42L}"
        let draft = drafts.install(target, revision: 0, text: text, reload: false)
        draft.tree.choose(NBTOutline.row(.long(42), path: [.key("value")]), value: .long(42), source: text)
        draft.tree.field?.draft = "43"
        let state = drafts.historyState
        let captured = try XCTUnwrap(drafts.capture(target))
        XCTAssertTrue(drafts.isDirty)
        draft.tree.field?.draft = "44"
        XCTAssertFalse(drafts.discard(captured))
        drafts.restoreHistory(state, revision: 1)
        XCTAssertEqual(drafts.current(target)?.tree.field?.draft, "43")
        XCTAssertTrue(drafts.isDirty)
        XCTAssertTrue(drafts.discard(try XCTUnwrap(drafts.capture(target))))
        XCTAssertFalse(drafts.isDirty)
    }

    func testChoosingAnotherFieldKeepsPendingInputUntilExplicitCancel() {
        let input = NBTTreeInput()
        let text = "{Health:20f,Air:300s}"
        input.choose(NBTOutline.row(.float(20), path: [.key("Health")]), value: .float(20), source: text)
        input.field?.draft = "7"
        input.choose(NBTOutline.row(.short(300), path: [.key("Air")]), value: .short(300), source: text)
        XCTAssertEqual(input.field?.row.path, [.key("Health")])
        XCTAssertEqual(input.field?.draft, "7")
        XCTAssertTrue(input.hasChanges)
        XCTAssertTrue(input.field?.feedback.contains("Set or cancel") == true)
        input.discard()
        input.choose(NBTOutline.row(.short(300), path: [.key("Air")]), value: .short(300), source: text)
        XCTAssertEqual(input.field?.row.path, [.key("Air")])
        XCTAssertFalse(input.hasChanges)
    }

    func testLargeNBTRefreshIsScheduledOutsideTheMainActorAndFieldChangesKeepTypes() async throws {
        let worker = WorkPool(name: "NBT field fixture", count: 1)
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Worker blocked")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let fields = NBTFieldSession(worker: worker)
        let text = "{Health:13f,values:[" + Array(repeating: "1L", count: 10_000).joined(separator: ",") + "]}"
        let refresh = Task { await fields.refresh(text, search: "") }
        for _ in 0..<200 where worker.outstanding < 2 { await Task.yield() }
        XCTAssertGreaterThan(worker.outstanding, 1)
        XCTAssertNil(fields.root)
        gate.signal()
        _ = try await holding.value
        await refresh.value
        XCTAssertTrue(fields.rows.isEmpty)
        XCTAssertEqual(fields.root?["values"]?.items.count, 10_000)
        let updated = try await fields.replacing(text, at: [.key("Health")], with: "14", player: false)
        XCTAssertEqual(fields.root?["Health"], .float(13))
        XCTAssertEqual(try SNBT.decode(updated)["Health"], .float(14))
        await fields.refresh(updated, search: "")
        XCTAssertTrue(fields.rows.isEmpty)
        XCTAssertEqual(fields.root?["Health"], .float(14))
        await fields.refresh(updated, search: "Health")
        XCTAssertEqual(fields.rows.map(\.label), ["Health"])
        await fields.refresh("{invalid", search: "")
        XCTAssertNil(fields.root)
        XCTAssertTrue(fields.problem.contains("error"))
    }
}
