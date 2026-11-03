import Document
import Editing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class TransformPreviewTests: XCTestCase {
    func testIdentityRestoresOriginalMetadataAndKeepsLocalRedoAndDocumentHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let selection = BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 6, y: 3, z: 5))
        editing.select(selection)
        editing.setApplyImmediately(false)
        let original = try await editing.document.readSelection(try XCTUnwrap(editing.selectionRequest))
        let before = await editing.document.history()
        for _ in 0..<4 {
            editing.blockTransform.turn(around: .x, quarters: 1, in: editing)
            editing.blockTransform.finish(in: editing)
        }
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.blockTransform.isUnchanged)
        let restored = try XCTUnwrap(editing.preview?.placement?.clipboard)
        XCTAssertEqual(restored.palette, original.value.palette)
        XCTAssertEqual(restored.indices, original.value.indices)
        XCTAssertEqual(restored.objects, original.value.objects)
        XCTAssertEqual(restored.entities, original.value.entities)
        editing.undo()
        await editing.waitForAction()
        XCTAssertNotEqual(editing.blockTransform.rotation, .identity)
        XCTAssertTrue(editing.blockTransform.canRedo)
        editing.redo()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.blockTransform.isUnchanged)
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        let after = await editing.document.history()
        XCTAssertEqual(after, before)
        await fixture.session.shutdown()
    }

    func testMirrorMoveBranchAndApplyHaveLocalStepsAndOneDocumentUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let selection = BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 6, y: 3, z: 5))
        editing.select(selection)
        editing.setApplyImmediately(false)
        let before = await editing.document.snapshot().stateDigest
        let history = await editing.document.history()
        for _ in 0..<2 {
            editing.blockTransform.mirror(around: .x, in: editing)
            editing.blockTransform.finish(in: editing)
        }
        await editing.waitForAction()
        XCTAssertTrue(editing.blockTransform.isUnchanged)
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(editing.blockTransform.rotation.reflected)
        editing.blockTransform.move(selection.lower + SIMD3(5, 0, 0), in: editing)
        editing.blockTransform.finish(in: editing)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertFalse(editing.blockTransform.canRedo)
        editing.apply()
        await editing.waitForAction()
        let accepted = await editing.document.snapshot().stateDigest
        let appliedHistory = await editing.document.history()
        XCTAssertNotEqual(accepted, before)
        XCTAssertEqual(appliedHistory.entries.count, history.entries.count + 1)
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone, before)
        editing.redo()
        await editing.waitForAction()
        let redone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(redone, accepted)
        await fixture.session.shutdown()
    }

    func testNewSelectionRejectsAnUnfinishedTransform() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 6, y: 3, z: 5)))
        editing.setApplyImmediately(false)
        editing.blockTransform.turn(around: .y, quarters: 1, in: editing)
        editing.blockTransform.finish(in: editing)
        let next = BlockSelection(.zero, .zero)
        editing.select(next)
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, next)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.blockTransform.active)
        await fixture.session.shutdown()
    }

    func testRefusedMirrorCannotApplyThePreviousPreviewOnRelease() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let selection = BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 6, y: 3, z: 5))
        let stairs = BlockState(name: "minecraft:oak_stairs", properties: ["facing": "north", "half": "bottom", "shape": "straight", "waterlogged": "false"])
        let change = try await editing.document.fill(selection, with: stairs, id: UUID())
        await editing.changed(change)
        await editing.refreshStatus()
        editing.select(selection)
        editing.setApplyImmediately(false)
        editing.blockTransform.turn(around: .x, quarters: 1, in: editing)
        editing.blockTransform.finish(in: editing)
        await editing.waitForAction()
        let previous = try XCTUnwrap(editing.preview?.placement)
        let before = await editing.document.history()
        editing.blockTransform.mirror(around: .x, in: editing)
        editing.blockTransform.finish(in: editing, immediately: true)
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.clipboard.indices, previous.clipboard.indices)
        XCTAssertFalse(editing.canApplyPreview)
        editing.apply()
        await editing.waitForAction()
        let after = await editing.document.history()
        XCTAssertEqual(after, before)
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(editing.blockTransform.canApply)
        editing.cancel()
        await fixture.session.shutdown()
    }
}
