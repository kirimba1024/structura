import DataEditing
import Document
import Editing
import Formats
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateCaptureFreshnessTests: XCTestCase {
    private enum Change {
        case cleanArrival, cleanReload, lateText, discardedInput
    }

    func testACompletedCleanInspectionDoesNotInvalidateTheSelectedGhast() async throws {
        try await checkCapture(.cleanArrival, accepted: true)
    }

    func testReloadingAnUneditedInspectionDoesNotInvalidateTheCopy() async throws {
        try await checkCapture(.cleanReload, accepted: true)
    }

    func testNewDataInputRejectsTheOldCaptureWithoutChangingTheSource() async throws {
        try await checkCapture(.lateText, accepted: false)
    }

    func testDiscardingCapturedInventoryInputStillRejectsTheOldCapture() async throws {
        try await checkCapture(.discardedInput, accepted: false)
    }

    private func checkCapture(_ change: Change, accepted: Bool) async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:ghast")
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        await editing.waitForDataChange()
        let request = try XCTUnwrap(editing.selectionRequest)
        let target = NBTEditInput.Target.entities(request)
        let text = try SNBT.encode(.compound(["Entities": .list(type: 10, [entity.data])]))
        editing.objectModel.dataInput.deactivate()
        if change == .cleanReload || change == .discardedInput {
            let draft = editing.objectModel.dataInput.install(target, revision: editing.documentRevision, text: text, reload: false)
            if change == .discardedInput {
                let slot = draft.inventory.editor(key: "Items", path: [.key("Entities"), .index(0)], dataVersion: 3955)
                slot.choose(0, entries: [:])
                slot.item = "minecraft:diamond"
                slot.countText = "2"
            }
        }
        let initial = editing.isolationCopyDraft
        let before = await editing.document.snapshot()
        let bytes = try Data(contentsOf: fixture.file)
        root.isolateSelection()
        XCTAssertTrue(root.workshop.capturingIsolation)
        switch change {
        case .cleanArrival:
            _ = editing.objectModel.dataInput.install(target, revision: editing.documentRevision, text: text, reload: false)
        case .cleanReload:
            _ = editing.objectModel.dataInput.install(target, revision: editing.documentRevision, text: text, reload: true)
        case .lateText:
            _ = editing.objectModel.dataInput.install(target, revision: editing.documentRevision, text: text, reload: false)
            let updated = try NBTPath(components: [.key("Entities"), .index(0), .key("CustomCow")]).replacing(in: SNBT.decode(text), with: .long(73))
            editing.objectModel.entitiesNBT = try SNBT.encode(updated)
        case .discardedInput:
            XCTAssertTrue(editing.objectModel.dataInput.discard(try XCTUnwrap(initial)))
        }
        await root.workshop.waitUntilReady()
        let room = root.workshop.activeEditor
        XCTAssertEqual(room != nil, accepted)
        let stale = root.issues.issues.filter { $0.text.contains("source data changed") }
        XCTAssertEqual(stale.isEmpty, accepted)
        if let copy = room?.editing {
            XCTAssertEqual(copy.selectedEntity?.data["UUID"], entity.data["UUID"])
            XCTAssertEqual(copy.selectedEntity?.data["CustomCow"], .long(42))
            XCTAssertFalse(copy.statusModel.isDirty)
        }
        let after = await editing.document.snapshot()
        let history = await editing.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }
}
