import Editing
import Formats
import Voxel
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class DeleteWorkflowTests: XCTestCase {
    func testAreaEraseUsesTheSameContainedWaterRuleAndIgnoresThePaintFilter() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 10, y: 1, z: 2)
        let plant = try BlockCatalog.resolve("kelp")
        _ = try await editing.document.fill(BlockSelection(point, point), with: plant, id: UUID())
        editing.select(BlockSelection(point, point))
        editing.materialModel.filterExpression = "minecraft:stone"
        editing.propose(erase: true)
        await editing.previewWork.wait()
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
        XCTAssertEqual(prepared.command.changedBlocks, 1)
        XCTAssertEqual(prepared.command.pages.first?.after.page.state(10, 1, 2), try BlockCatalog.resolve("water"))
        editing.apply()
        await editing.waitForAction()
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(10, 1, 2), plant)
        await fixture.session.shutdown()
    }

    func testDeletePreviewsBlocksAndCreaturesTogetherAndKeepsWaterThroughCancelApplyAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let kelp = try BlockCatalog.resolve("kelp")
        let value = fixture.value
        var indices = value.indices
        let index = point.x + point.z * value.size.x + point.y * value.size.x * value.size.z
        indices[index] = UInt32(value.palette.count)
        let seeded = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette + [kelp], indices: indices, objects: value.objects,
            entities: value.entities)
        try StructureFormat.write(seeded, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bounds = BlockSelection(.zero, .init(x: 6, y: 2, z: 6))
        editing.setApplyImmediately(false)
        editing.select(bounds)
        let initial = try await editing.document.column(point.column)
        let before = try XCTUnwrap(initial)
        EditorCommand.delete.perform(in: session)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        XCTAssertFalse(EditorCommand.delete.enabled(in: session))
        let pending = await editing.document.history()
        XCTAssertTrue(pending.entries.isEmpty)
        let untouched = try await editing.document.column(point.column)
        XCTAssertEqual(untouched?.sections, before.sections)
        XCTAssertEqual(untouched?.entities, before.entities)
        EditorCommand.cancel.perform(in: session)
        XCTAssertNil(editing.preview)
        EditorCommand.delete.perform(in: session)
        await editing.previewWork.wait()
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        let removed = try await editing.document.column(point.column)
        XCTAssertEqual(removed?.sections[0]?.state(1, 1, 1), try BlockCatalog.resolve("water"))
        XCTAssertEqual(removed?.sections[0]?.state(0, 0, 0), .air)
        XCTAssertEqual(removed?.sections[0]?.state(7, 0, 0).name, "minecraft:stone")
        XCTAssertTrue(removed?.blockEntities.isEmpty == true)
        XCTAssertTrue(removed?.entities.isEmpty == true)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.commandID, prepared.command.identifier)
        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.sections, before.sections)
        XCTAssertEqual(restored?.blockEntities, before.blockEntities)
        XCTAssertEqual(restored?.entities, before.entities)
        EditorCommand.redo.perform(in: session)
        await editing.waitForAction()
        let redone = try await editing.document.column(point.column)
        XCTAssertEqual(redone?.sections, removed?.sections)
        XCTAssertEqual(redone?.entities, removed?.entities)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testDeletingOneCreatureHonorsBothApplyModesAndDoesNotChangeBlocksOrItsNeighbor() async throws {
        for immediate in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let editing = try XCTUnwrap(fixture.session.editing)
            let initial = try await editing.document.column(.init(x: 0, z: 0))
            let before = try XCTUnwrap(initial)
            editing.setApplyImmediately(immediate)
            editing.select(try XCTUnwrap(before.entities.first))
            EditorCommand.delete.perform(in: fixture.session)
            await editing.waitForAction()
            if !immediate {
                XCTAssertNotNil(editing.preview)
                let unchanged = try await editing.document.column(before.address)
                XCTAssertEqual(unchanged?.entities, before.entities)
                await editing.previewWork.wait()
                EditorCommand.apply.perform(in: fixture.session)
                await editing.waitForAction()
            }
            let after = try await editing.document.column(before.address)
            XCTAssertNil(editing.preview)
            XCTAssertEqual(after?.sections, before.sections)
            XCTAssertEqual(after?.blockEntities, before.blockEntities)
            XCTAssertEqual(after?.entities, Array(before.entities.dropFirst()))
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            EditorCommand.undo.perform(in: fixture.session)
            await editing.waitForAction()
            let restored = try await editing.document.column(before.address)
            XCTAssertEqual(restored?.entities, before.entities)
            await fixture.session.shutdown()
        }
    }
}
