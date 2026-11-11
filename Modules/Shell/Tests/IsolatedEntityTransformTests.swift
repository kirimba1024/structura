import Document
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolatedEntityTransformTests: XCTestCase {
    func testGhastPreviewMoveShowsTheModelExpandsTheSchematicAndSurvivesSaveUndoAndRedo() async throws {
        try await checkMove(immediately: false)
    }

    func testGhastImmediateMoveShowsTheModelExpandsTheSchematicAndSurvivesSaveUndoAndRedo() async throws {
        try await checkMove(immediately: true)
    }

    private func checkMove(immediately: Bool) async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:ghast")
        defer { fixture.remove() }
        var value = fixture.value
        guard case .compound(var fields)? = value.entities?.first else { return XCTFail("Expected a ghast") }
        fields["Health"] = .float(5)
        fields["ForeignEmpty"] = .list(type: 8, [])
        value.entities?[0] = .compound(fields)
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let column = try await source.document.column(.init(x: 0, z: 0))
        source.select(try XCTUnwrap(column?.entities.first))
        await source.waitForSelection()
        let sourceRevision = source.documentRevision
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor, "Isolate was not created")
        let editing = try XCTUnwrap(room.editing)
        await editing.waitForSelection()
        editing.setApplyImmediately(immediately)
        let originalBounds = try XCTUnwrap(editing.documentBounds)
        let ghast = try XCTUnwrap(editing.selectedEntity)
        let shape = try XCTUnwrap(editing.sceneEntityBox)
        let before = await editing.document.snapshot()
        var pose = EntityPose(ghast)
        let distance = Double(originalBounds.upper.x - originalBounds.lower.x) + 5
        pose.position.x += distance
        room.entityTransform.activate(.move, in: room)
        room.entityTransform.update(pose, in: room)
        await editing.previewWork.wait()
        XCTAssertNil(editing.previewFailure, editing.previewDetail)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertNotNil(editing.presentedPreview?.edit)
        XCTAssertNotNil(editing.presentedPreview?.render)
        XCTAssertEqual(editing.sceneEntity?.position, pose.position)
        let previewBox = try XCTUnwrap(editing.sceneEntityBox)
        XCTAssertEqual(previewBox.lower.x - shape.lower.x, distance, accuracy: 0.001)
        XCTAssertEqual(previewBox.upper.x - shape.upper.x, distance, accuracy: 0.001)
        let beforeApply = await editing.document.snapshot()
        XCTAssertEqual(beforeApply.stateDigest, before.stateDigest)
        XCTAssertEqual(editing.documentBounds, originalBounds)
        let target = try BlockPosition.containing(pose.position)
        let grown = originalBounds.union(BlockSelection(target, target))
        XCTAssertEqual(editing.schematicExpansion, grown)
        if immediately {
            room.entityTransform.finishGesture(in: room)
        } else {
            editing.cancel()
            await editing.previewWork.wait()
            XCTAssertEqual(editing.sceneEntity?.data, ghast.data)
            XCTAssertEqual(editing.documentBounds, originalBounds)
            room.entityTransform.activate(.move, in: room)
            room.entityTransform.update(pose, in: room)
            await editing.previewWork.wait()
            editing.apply()
        }
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, grown)
        XCTAssertNil(editing.schematicExpansion)
        XCTAssertEqual(editing.selectedEntity?.position, pose.position)
        let moved = try XCTUnwrap(editing.selectedEntity)
        XCTAssertEqual(moved.data["UUID"], ghast.data["UUID"])
        XCTAssertEqual(moved.data["Health"], .float(5))
        XCTAssertEqual(moved.data["ForeignEmpty"], .list(type: 8, []))
        XCTAssertEqual(moved.data["CustomCow"], .long(42))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, originalBounds)
        XCTAssertEqual(editing.selectedEntity?.data, ghast.data)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, grown)
        XCTAssertEqual(editing.selectedEntity?.data, moved.data)
        let file = fixture.root.appendingPathComponent(immediately ? "immediate.nbt" : "preview.nbt")
        try await editing.saveAccepted(destination: file)
        let saved = try StructureSource(file: file)
        XCTAssertEqual(saved.bounds, grown)
        let savedEntities = saved.columns.values.flatMap(\.entities)
        XCTAssertEqual(savedEntities.count, 1)
        XCTAssertEqual(savedEntities.first?.data, moved.data)
        XCTAssertEqual(source.documentRevision, sourceRevision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertFalse(source.statusModel.isDirty)
        await root.shutdown()
    }
}
