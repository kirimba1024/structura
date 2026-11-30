import DataEditing
import Document
import Editing
import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class DataPreviewContinuityTests: XCTestCase {
    func testSameDraftRefreshKeepsThePublishedPreviewAndApplyWaitsForTheNewInput() async throws {
        for entities in [false, true] {
            try await withEditor(entities: entities) { fixture, editing, context in
                let document = editing.document
                let source = try await document.column(.init(x: 0, z: 0))
                let original = try XCTUnwrap(source)
                let file = try Data(contentsOf: fixture.file)
                try self.update(context, in: editing, to: 123)
                fixture.session.refreshDataPreview(context)
                await fixture.session.waitForDataPreview()
                let shown = try XCTUnwrap(editing.presentedPreview)
                let command = try XCTUnwrap(shown.edit).identifier
                XCTAssertNotNil(shown.render)
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)

                let began = self.expectation(description: "Automatic NBT refresh held, entities \(entities)")
                let release = DispatchSemaphore(value: 0)
                defer { release.signal() }
                let pool = editing.previewPool
                let blocking = Task {
                    try await pool.run {
                        began.fulfill()
                        release.wait()
                    }
                }
                await self.fulfillment(of: [began], timeout: 5)
                try self.update(context, in: editing, to: 124)
                if entities {
                    let draft = try XCTUnwrap(context.draft(in: editing))
                    await draft.properties.refresh(draft.text, entities: true, dataVersion: 3955)
                    let property = try XCTUnwrap(draft.properties.fields.first { $0.path.last == .key("NoAI") })
                    draft.properties.edit("1", property: property)
                }
                XCTAssertFalse(editing.canApplyPreview)
                fixture.session.refreshDataPreview(context)
                XCTAssertEqual(editing.presentedPreview?.edit?.identifier, command)
                XCTAssertEqual(editing.presentedPreview?.render?.identity, shown.render?.identity)
                let deadline = Date(timeIntervalSinceNow: 5)
                while pool.outstanding < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(1)) }
                XCTAssertGreaterThanOrEqual(pool.outstanding, 2)
                XCTAssertEqual(editing.presentedPreview?.edit?.identifier, command)
                XCTAssertEqual(editing.presentedPreview?.render?.identity, shown.render?.identity)
                XCTAssertNotEqual(editing.previewGeneration, shown.generation)
                XCTAssertEqual(editing.previewDataInput, context.draft(in: editing)?.snapshot())
                let refreshing = fixture.session.dataWork.preview.task
                let preparing = editing.previewWork.task
                editing.apply()
                release.signal()
                try await blocking.value
                await preparing?.value
                await refreshing?.value
                await editing.waitForAction()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                XCTAssertFalse(editing.objectModel.dataInput.isDirty)
                try await self.assertContent(editing, original: original, entities: entities, value: 124)
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
                editing.undo()
                await editing.waitForAction()
                try await self.assertContent(editing, original: original, entities: entities)
                editing.redo()
                await editing.waitForAction()
                try await self.assertContent(editing, original: original, entities: entities, value: 124)
                XCTAssertEqual(try Data(contentsOf: fixture.file), file)
            }
        }
    }

    func testInvalidAndRevertedInputCannotAcceptTheLastPublishedPreview() async throws {
        for entities in [false, true] {
            try await withEditor(entities: entities) { fixture, editing, context in
                let session = fixture.session
                let draft = try XCTUnwrap(context.draft(in: editing))
                let baseline = draft.text
                let before = await editing.document.snapshot()
                let file = try Data(contentsOf: fixture.file)
                try self.update(context, in: editing, to: 123)
                session.refreshDataPreview(context)
                await session.waitForDataPreview()
                let shown = try XCTUnwrap(editing.presentedPreview)
                let previousFileMessage = editing.statusModel.fileMessage
                editing.objectModel.dataInput.update(draft.target, to: "{")
                session.refreshDataPreview(context)
                XCTAssertEqual(editing.presentedPreview?.edit?.identifier, shown.edit?.identifier)
                XCTAssertEqual(editing.presentedPreview?.render?.identity, shown.render?.identity)
                await session.waitForDataPreview()
                XCTAssertFalse(editing.canApplyPreview)
                XCTAssertEqual(editing.presentedPreview?.edit?.identifier, shown.edit?.identifier)
                if entities {
                    XCTAssertFalse(editing.statusModel.fileMessage.isEmpty)
                    XCTAssertNotEqual(editing.statusModel.fileMessage, previousFileMessage)
                } else {
                    XCTAssertNotNil(editing.statusModel.actionError)
                }
                editing.apply()
                await editing.waitForAction()
                let rejected = await editing.document.snapshot()
                XCTAssertEqual(rejected.stateDigest, before.stateDigest)
                editing.objectModel.dataInput.update(draft.target, to: baseline)
                try self.update(context, in: editing, to: 124)
                session.refreshDataPreview(context)
                await session.waitForDataPreview()
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                XCTAssertNotEqual(editing.presentedPreview?.edit?.identifier, shown.edit?.identifier)
                XCTAssertEqual(editing.previewDataInput, context.draft(in: editing)?.snapshot())
                editing.objectModel.dataInput.update(draft.target, to: baseline)
                XCTAssertFalse(context.draft(in: editing)?.isDirty == true)
                session.refreshDataPreview(context)
                await session.waitForDataPreview()
                await editing.previewWork.wait()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                XCTAssertNil(editing.previewDataInput)
                XCTAssertFalse(editing.canApplyPreview)
                let after = await editing.document.snapshot()
                let history = await editing.document.history()
                XCTAssertEqual(after.stateDigest, before.stateDigest)
                XCTAssertTrue(history.entries.isEmpty)
                XCTAssertEqual(try Data(contentsOf: fixture.file), file)
            }
        }
    }

    func testRejectDuringAutomaticRefreshPreventsLatePublication() async throws {
        for entities in [false, true] {
            try await withEditor(entities: entities) { fixture, editing, context in
                let session = fixture.session
                let baseline = try XCTUnwrap(context.draft(in: editing)).text
                let before = await editing.document.snapshot()
                let file = try Data(contentsOf: fixture.file)
                try self.update(context, in: editing, to: 123)
                session.refreshDataPreview(context)
                await session.waitForDataPreview()
                let shown = try XCTUnwrap(editing.presentedPreview)
                let began = self.expectation(description: "Rejected automatic NBT refresh held, entities \(entities)")
                let release = DispatchSemaphore(value: 0)
                defer { release.signal() }
                let pool = editing.previewPool
                let blocking = Task {
                    try await pool.run {
                        began.fulfill()
                        release.wait()
                    }
                }
                await self.fulfillment(of: [began], timeout: 5)
                try self.update(context, in: editing, to: 124)
                session.refreshDataPreview(context)
                let refreshing = session.dataWork.preview.task
                let deadline = Date(timeIntervalSinceNow: 5)
                while pool.outstanding < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(1)) }
                XCTAssertGreaterThanOrEqual(pool.outstanding, 2)
                XCTAssertEqual(editing.presentedPreview?.edit?.identifier, shown.edit?.identifier)
                let preparing = editing.previewWork.task
                session.rejectDataEditorChanges(context)
                await session.waitForDataAcceptance()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                release.signal()
                try await blocking.value
                await preparing?.value
                await refreshing?.value
                await editing.previewWork.wait()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                XCTAssertNil(editing.previewFailure)
                XCTAssertEqual(context.draft(in: editing)?.text, baseline)
                XCTAssertFalse(editing.objectModel.dataInput.isDirty)
                let after = await editing.document.snapshot()
                let history = await editing.document.history()
                XCTAssertEqual(after.stateDigest, before.stateDigest)
                XCTAssertTrue(history.entries.isEmpty)
                XCTAssertEqual(try Data(contentsOf: fixture.file), file)
            }
        }
    }

    private func withEditor(
        entities: Bool, verify: @MainActor (EditorFeedbackFixture, EditingSession, DataEditorContext) async throws -> Void
    ) async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        do {
            let editing = try XCTUnwrap(fixture.session.editing)
            fixture.session.setApplyImmediately(false)
            if entities {
                let column = try await editing.document.column(.init(x: 0, z: 0))
                editing.select(try XCTUnwrap(column?.entities.first))
            } else {
                editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
            }
            await editing.waitForSelection()
            fixture.session.openDataEditor(entities: entities, tab: .nbt)
            await editing.waitForDataChange()
            let context = try XCTUnwrap(fixture.session.activeDataContext)
            _ = try XCTUnwrap(context.draft(in: editing))
            try await verify(fixture, editing, context)
        } catch {
            await fixture.session.shutdown()
            throw error
        }
        await fixture.session.shutdown()
    }

    private func update(_ context: DataEditorContext, in editing: EditingSession, to value: Int64) throws {
        let draft = try XCTUnwrap(context.draft(in: editing))
        let path =
            context.target == .entities
            ? NBTPath(components: [.key("Entities"), .index(0), .key("CustomCow")]) : NBTPath(components: [.key("CustomChest")])
        let text = try SNBT.encode(path.replacing(in: SNBT.decode(draft.text), with: .long(value)))
        editing.objectModel.dataInput.update(draft.target, to: text)
    }

    private func assertContent(_ editing: EditingSession, original: ChunkColumn, entities: Bool, value: Int64? = nil) async throws {
        let loaded = try await editing.document.column(original.address)
        let current = try XCTUnwrap(loaded)
        XCTAssertEqual(Set(current.sections.keys), Set(original.sections.keys))
        for (y, section) in original.sections {
            let updated = try XCTUnwrap(current.sections[y])
            XCTAssertTrue(
                (0..<4096).allSatisfy { index in
                    updated.state(index & 15, index >> 8, (index >> 4) & 15) == section.state(index & 15, index >> 8, (index >> 4) & 15)
                }, "Terrain states changed in section \(y)")
        }
        var expectedEntities = original.entities.map(\.data)
        var expectedObjects = original.blockEntities.map(\.data)
        if let value {
            if entities {
                expectedEntities[0] = try NBTPath("CustomCow").replacing(in: expectedEntities[0], with: .long(value))
                guard case .compound(var fields) = expectedEntities[0] else { return XCTFail("Expected an entity compound") }
                fields["NoAI"] = .byte(1)
                expectedEntities[0] = .compound(fields)
            } else {
                expectedObjects[0] = try NBTPath("CustomChest").replacing(in: expectedObjects[0], with: .long(value))
            }
        }
        XCTAssertEqual(current.entities.map(\.data), expectedEntities)
        XCTAssertEqual(current.blockEntities.map(\.data), expectedObjects)
    }
}
