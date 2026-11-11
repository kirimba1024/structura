import DataEditing
import Document
import Editing
import Formats
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class NBTPreviewAcceptanceTests: XCTestCase {
    private let chest = BlockPosition(x: 2, y: 1, z: 2)

    func testReplacingANBTPreviewDoesNotBindItsUnsavedInputToAnotherCommand() async throws {
        for entities in [false, true] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            let gate = NBTPreviewGate {}
            let (editing, target) = try await editor(fixture, entities: entities, gate: gate)
            try update(target, in: editing, to: 91)
            preview(in: editing, entities: entities)
            await editing.waitForDataChange()
            await editing.previewWork.wait()
            try update(target, in: editing, to: 92)
            let text = try XCTUnwrap(editing.objectModel.drafts.current(target)?.text)
            XCTAssertFalse(editing.canApplyPreview)
            XCTAssertTrue(editing.submit(.edit(RegionEdit(selection: BlockSelection(.zero, .zero), state: .air)), immediately: false))
            await editing.previewWork.wait()
            XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
            editing.apply()
            await editing.waitForAction()
            let column = try await editing.document.column(.init(x: 0, z: 0))
            XCTAssertEqual(column?.sections[0]?.state(0, 0, 0), .air)
            XCTAssertNil(column?.blockEntities.first { $0.position == chest }?.data["test:accepted"])
            XCTAssertTrue(column?.entities.allSatisfy { $0.data["test:accepted"] == nil } == true)
            XCTAssertEqual(editing.objectModel.drafts.current(target)?.text, text)
            XCTAssertTrue(editing.objectModel.drafts.current(target)?.isDirty == true)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            await editing.finish()
        }
    }

    func testCancelledApplyCanAcceptTheSameBlockOrEntityDraftAndSaveOnce() async throws {
        for entities in [false, true] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            let began = expectation(description: "NBT preview held before acceptance")
            let gate = NBTPreviewGate { began.fulfill() }
            defer { Task { await gate.release() } }
            let (editing, target) = try await editor(fixture, entities: entities, gate: gate)
            let original = try fixture.root(folder: entities ? "entities" : "region")
            try update(target, in: editing, to: 91)
            await gate.hold()
            preview(in: editing, entities: entities)
            await editing.waitForDataChange()
            let rendering = editing.previewWork.task
            await fulfillment(of: [began], timeout: 5)
            editing.apply()
            await Task.yield()
            editing.cancel()
            await editing.waitForAction()
            XCTAssertNotNil(editing.preview)
            XCTAssertTrue(editing.objectModel.drafts.current(target)?.isDirty == true)
            let cancelled = await editing.document.status()
            let empty = await editing.document.history()
            XCTAssertEqual(cancelled.revision, 0)
            XCTAssertTrue(empty.entries.isEmpty)
            XCTAssertEqual(try fixture.root(folder: entities ? "entities" : "region"), original)
            await gate.release()
            await rendering?.value
            XCTAssertTrue(editing.canApplyPreview)
            editing.apply()
            await editing.waitForAction()
            XCTAssertFalse(editing.objectModel.drafts.isDirty)
            XCTAssertNil(editing.preview)
            XCTAssertEqual(try fixture.root(folder: entities ? "entities" : "region"), original)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            editing.save()
            await editing.waitForAcceptedWrites()
            XCTAssertFalse(editing.statusModel.isDirty)
            try assertSaved(fixture, entities: entities, value: 91)
            await editing.finish()
        }
    }

    func testNewerInputAfterCancelRejectsTheOldPreviewAndReturnsToItsOwner() async throws {
        for entities in [false, true] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            let began = expectation(description: "NBT preview held before new input")
            let gate = NBTPreviewGate { began.fulfill() }
            defer { Task { await gate.release() } }
            let (editing, target) = try await editor(fixture, entities: entities, gate: gate)
            try update(target, in: editing, to: 91)
            await gate.hold()
            preview(in: editing, entities: entities)
            await editing.waitForDataChange()
            let rendering = editing.previewWork.task
            await fulfillment(of: [began], timeout: 5)
            editing.apply()
            await Task.yield()
            editing.cancel()
            await editing.waitForAction()
            try update(target, in: editing, to: 92)
            XCTAssertFalse(editing.canApplyPreview)
            await gate.release()
            await rendering?.value
            XCTAssertFalse(editing.canApplyPreview)
            editing.apply()
            await editing.waitForAction()
            let unchanged = await editing.document.status()
            let empty = await editing.document.history()
            XCTAssertEqual(unchanged.revision, 0)
            XCTAssertTrue(empty.entries.isEmpty)
            editing.cancel()
            XCTAssertNil(editing.preview)
            let savedInput = try XCTUnwrap(editing.objectModel.drafts.current(target))
            editing.choose(BlockPosition(x: 514, y: 1, z: 2), extending: false)
            editing.inspectBlock()
            await editing.waitForDataChange()
            XCTAssertTrue(editing.objectModel.drafts.current(target)?.isDirty == true)
            XCTAssertEqual(editing.objectModel.drafts.current(target)?.text, savedInput.text)
            if entities {
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fixture.parent])).first)
                editing.select(entity)
                editing.inspectEntities(reload: false)
            } else {
                editing.choose(chest, extending: false)
                editing.inspectBlock(reload: false)
            }
            await editing.waitForDataChange()
            XCTAssertEqual(editing.objectModel.drafts.current(target)?.id, savedInput.id)
            preview(in: editing, entities: entities)
            await editing.waitForDataChange()
            await editing.previewWork.wait()
            XCTAssertTrue(editing.canApplyPreview)
            editing.apply()
            await editing.waitForAction()
            editing.save()
            await editing.waitForAcceptedWrites()
            let accepted = await editing.document.history()
            XCTAssertEqual(accepted.entries.count, 1)
            XCTAssertFalse(editing.objectModel.drafts.isDirty)
            try assertSaved(fixture, entities: entities, value: 92)
            await editing.finish()
        }
    }

    private func editor(_ fixture: SaveWorldFixture, entities: Bool, gate: NBTPreviewGate) async throws -> (EditingSession, NBTDraftSession.Target) {
        let editing = EditingSession(
            document: fixture.document(),
            showPreview: { _ in
                await gate.wait()
                return nil
            }
        ) { _ in }
        let target: NBTDraftSession.Target
        if entities {
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fixture.parent])).first)
            editing.select(entity)
            target = .entities(try XCTUnwrap(editing.selectionRequest))
            editing.inspectEntities()
        } else {
            editing.choose(chest, extending: false)
            target = .block(chest)
            editing.inspectBlock()
        }
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        _ = try XCTUnwrap(editing.objectModel.drafts.current(target))
        return (editing, target)
    }

    private func update(_ target: NBTDraftSession.Target, in editing: EditingSession, to value: Int64) throws {
        let draft = try XCTUnwrap(editing.objectModel.drafts.current(target))
        let root = try SNBT.decode(draft.text)
        switch target {
        case .block:
            var fields = try SaveWorldFixture.fields(root)
            fields["test:accepted"] = .long(value)
            editing.objectModel.objectNBT = try SNBT.encode(.compound(fields))
        case .entities:
            var fields = try SaveWorldFixture.fields(XCTUnwrap(root["Entities"]?.items.first))
            fields["test:accepted"] = .long(value)
            let changed = try NBTPath(components: [.key("Entities"), .index(0)]).replacing(in: root, with: .compound(fields))
            editing.objectModel.entitiesNBT = try SNBT.encode(changed)
        }
    }

    private func preview(in editing: EditingSession, entities: Bool) {
        if entities { editing.proposeEntities() } else { editing.proposeNBT() }
    }

    private func assertSaved(_ fixture: SaveWorldFixture, entities: Bool, value: Int64) throws {
        let root = try fixture.root(folder: entities ? "entities" : "region")
        let object = try XCTUnwrap(root[entities ? "Entities" : "block_entities"]?.items.first)
        XCTAssertEqual(object["test:accepted"], .long(value))
        if entities {
            XCTAssertEqual(object["UUID"], fixture.parent["UUID"])
            XCTAssertEqual(object["test:entity"], SaveWorldFixture.typed)
            XCTAssertEqual(object["Passengers"], fixture.parent["Passengers"])
        } else {
            XCTAssertEqual(object["test:container"], SaveWorldFixture.typed)
            XCTAssertEqual(object["Items"]?.items.first?["test:item"], SaveWorldFixture.typed)
        }
    }
}

private actor NBTPreviewGate {
    private var held = false
    private var began: (@Sendable () -> Void)?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(_ began: @escaping @Sendable () -> Void) { self.began = began }
    func hold() { held = true }
    func wait() async {
        guard held else { return }
        began?()
        began = nil
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        held = false
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}
