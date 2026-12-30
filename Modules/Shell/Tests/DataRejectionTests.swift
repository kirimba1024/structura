import Concurrency
import DataEditing
import Document
import Editing
import Formats
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class DataRejectionTests: XCTestCase {
    private let chest = BlockPosition(x: 5, y: 1, z: 5)

    func testCancelledAcceptanceCannotFinishTheNextRequest() async {
        let work = DataEditorWork()
        let first = ExecutionGate()
        let second = ExecutionGate()
        let firstBegan = expectation(description: "First data request held")
        let firstEnded = expectation(description: "Cancelled data request completed")
        let secondBegan = expectation(description: "Next data request held")
        defer {
            Task {
                await first.release()
                await second.release()
            }
        }
        work.accept { _ in
            firstBegan.fulfill()
            await first.wait()
            firstEnded.fulfill()
        }
        await fulfillment(of: [firstBegan], timeout: 3)
        work.cancel()
        work.accept { _ in
            secondBegan.fulfill()
            await second.wait()
        }
        await fulfillment(of: [secondBegan], timeout: 3)
        await first.release()
        await fulfillment(of: [firstEnded], timeout: 3)
        XCTAssertTrue(work.accepting)
        await second.release()
        await work.waitForAcceptance()
        XCTAssertFalse(work.accepting)
    }

    func testRejectDuringApplyRemovesBlockAndEntityPreviewsBeforeLatePreparationReturns() async throws {
        for entities in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let (editing, context) = try await inspect(fixture, entities: entities)
            let session = fixture.session
            let original = try Data(contentsOf: fixture.file)
            let baseline = try XCTUnwrap(context.draft(in: editing)).text
            try update(editing, entities: entities, to: 123)
            if entities { editing.proposeEntities() } else { editing.proposeNBT() }
            await editing.waitForDataChange()
            await editing.previewWork.wait()
            _ = try XCTUnwrap(editing.preview)
            let gate = ExecutionGate()
            let began = expectation(description: "Preview preparation held")
            defer { Task { await gate.release() } }
            editing.previewWork.start { _ in
                began.fulfill()
                await gate.wait()
            }
            let preparation = editing.previewWork.task
            await fulfillment(of: [began], timeout: 5)
            editing.apply()
            session.rejectDataEditorChanges(context)
            let rejected = expectation(description: "Reject does not wait for the late preview")
            let waiting = Task {
                await session.waitForDataAcceptance()
                rejected.fulfill()
            }
            await fulfillment(of: [rejected], timeout: 3)
            XCTAssertNil(editing.preview)
            XCTAssertNil(editing.presentedPreview)
            XCTAssertFalse(editing.canApplyPreview)
            await gate.release()
            await preparation?.value
            await waiting.value
            await editing.previewWork.wait()
            XCTAssertNil(editing.preview)
            XCTAssertNil(editing.presentedPreview)
            XCTAssertEqual(context.draft(in: editing)?.text, baseline)
            XCTAssertFalse(editing.objectModel.dataInput.isDirty)
            let history = await editing.document.history()
            let state = await editing.document.status()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(state.revision, 0)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            await session.shutdown()
        }
    }

    func testRejectAfterAcceptanceKeepsTheCommittedChangeAndRequiresExplicitSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let (editing, context) = try await inspect(fixture)
        let session = fixture.session
        let original = try Data(contentsOf: fixture.file)
        try update(editing, to: 123)
        editing.proposeNBT()
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        let edits = try XCTUnwrap(editing.preview).validatedEdits()
        let draft = try XCTUnwrap(context.draft(in: editing))
        let gate = ExecutionGate()
        let accepted = expectation(description: "Document accepted NBT")
        let cancelled = expectation(description: "Reject reached the accepted operation")
        defer { Task { await gate.release() } }
        editing.perform(label: "Edit NBT", accepting: draft.snapshot()) { document, id in
            let change = try await document.edit(edits, label: "Edit NBT", id: id)
            await withTaskCancellationHandler {
                accepted.fulfill()
                await gate.wait()
            } onCancel: {
                cancelled.fulfill()
            }
            return change
        }
        await fulfillment(of: [accepted], timeout: 5)
        session.rejectDataEditorChanges(context)
        await fulfillment(of: [cancelled], timeout: 5)
        await gate.release()
        await session.waitForDataAcceptance()
        await editing.waitForDataChange()
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(123))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        editing.save()
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"], .long(123))
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testRejectKeepsRawAndInventoryInputTypedWhileCancellationIsPending() async throws {
        for inventory in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let (editing, context) = try await inspect(fixture)
            let session = fixture.session
            let original = try Data(contentsOf: fixture.file)
            try update(editing, to: 123)
            let draft = try XCTUnwrap(context.draft(in: editing))
            let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
            let gate = ExecutionGate()
            let began = expectation(description: "Data operation held")
            let cancelled = expectation(description: "Reject requested cancellation")
            defer { Task { await gate.release() } }
            holdChange(editing, gate: gate, began: began, cancelled: cancelled)
            await fulfillment(of: [began], timeout: 5)
            session.rejectDataEditorChanges(context)
            await fulfillment(of: [cancelled], timeout: 5)
            if inventory {
                input.choose(0, entries: [:])
                input.item = "minecraft:diamond"
                input.countText = "7"
            } else {
                try update(editing, to: 124)
            }
            let text = editing.objectModel.objectNBT
            await gate.release()
            await session.waitForDataAcceptance()
            await editing.waitForDataChange()
            let current = try XCTUnwrap(context.draft(in: editing))
            XCTAssertEqual(current.id, draft.id)
            XCTAssertEqual(current.text, text)
            XCTAssertTrue(current.isDirty)
            XCTAssertTrue(editing.statusModel.fileMessage.contains("New input"))
            if inventory {
                XCTAssertEqual(input.item, "minecraft:diamond")
                XCTAssertEqual(input.countText, "7")
                XCTAssertTrue(input.hasInputChanges)
            }
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            session.rejectDataEditorChanges(context)
            await session.waitForDataAcceptance()
            XCTAssertFalse(editing.objectModel.dataInput.isDirty)
            XCTAssertNil(editing.preview)
            XCTAssertTrue(editing.statusModel.fileMessage.isEmpty)
            XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(99))
            await session.shutdown()
        }
    }

    func testLeavingTheFormBeforeRejectStartsKeepsTheNextOwnersPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let (editing, context) = try await inspect(fixture)
        let session = fixture.session
        try update(editing, to: 123)
        let draft = try XCTUnwrap(context.draft(in: editing))
        session.rejectDataEditorChanges(context)
        session.showScene()
        let other = BlockPosition(x: 8, y: 0, z: 5)
        editing.choose(other, extending: false)
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.propose(erase: false)
        await session.waitForDataAcceptance()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.extent, BlockSelection(other, other))
        XCTAssertTrue(editing.canApplyPreview)
        XCTAssertNil(editing.objectModel.dataInput.current(draft.target))
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testLeavingAndReturningToTheSameFormRetiresRejectBeforeAndAfterItsWait() async throws {
        for waiting in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let (editing, context) = try await inspect(fixture)
            let session = fixture.session
            try update(editing, to: 123)
            let old = try XCTUnwrap(context.draft(in: editing)?.snapshot())
            XCTAssertTrue(old.isDirty)
            let gate = ExecutionGate()
            let began = waiting ? expectation(description: "Data operation held") : nil
            let cancelled = waiting ? expectation(description: "Reject waiting for cancellation") : nil
            defer { Task { await gate.release() } }
            if let began, let cancelled {
                holdChange(editing, gate: gate, began: began, cancelled: cancelled)
                await fulfillment(of: [began], timeout: 5)
            }
            session.rejectDataEditorChanges(context)
            if let cancelled { await fulfillment(of: [cancelled], timeout: 5) }
            session.showScene()
            session.showWorkspace(.data(context))
            XCTAssertNil(context.draft(in: editing))
            let current = editing.objectModel.dataInput.install(old.target, revision: editing.documentRevision, text: old.baseline, reload: false)
            XCTAssertNotEqual(current.id, old.id)
            try update(editing, to: 456)
            await gate.release()
            await session.waitForDataAcceptance()
            await editing.waitForDataChange()
            XCTAssertEqual(session.activeDataContext?.id, context.id)
            XCTAssertEqual(context.draft(in: editing)?.id, current.id)
            XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(456))
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            await session.shutdown()
        }
    }

    private func inspect(_ fixture: EditorFeedbackFixture, entities: Bool = false) async throws -> (EditingSession, DataEditorContext) {
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        if entities {
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
            editing.select(entity)
        } else {
            editing.choose(chest, extending: false)
        }
        await editing.waitForSelection()
        fixture.session.openDataEditor(entities: entities)
        await editing.waitForDataChange()
        let context = try XCTUnwrap(fixture.session.dataEditor)
        _ = try XCTUnwrap(context.draft(in: editing))
        return (editing, context)
    }

    private func update(_ editing: EditingSession, entities: Bool = false, to value: Int64) throws {
        if entities {
            let path = NBTPath(components: [.key("Entities"), .index(0), .key("CustomCow")])
            editing.objectModel.entitiesNBT = try SNBT.encode(path.replacing(in: SNBT.decode(editing.objectModel.entitiesNBT), with: .long(value)))
        } else {
            editing.objectModel.objectNBT = try SNBT.encode(
                NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(value)))
        }
    }

    private func holdChange(_ editing: EditingSession, gate: ExecutionGate, began: XCTestExpectation, cancelled: XCTestExpectation) {
        editing.perform(label: "Held data operation") { _, _ in
            await withTaskCancellationHandler {
                began.fulfill()
                await gate.wait()
            } onCancel: {
                cancelled.fulfill()
            }
            try Task.checkCancellation()
            throw WorldError.invalid("Held operation was not cancelled")
        }
    }
}
