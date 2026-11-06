import Document
import Formats
import Jigsaw
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkspaceOwnerContractTests: XCTestCase {
    func testReplacingAProjectKeepsRetainedPartHistoryOutsideProjectCommands() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let project = root.application.jigsaw
        let original = try Data(contentsOf: fixture.file)
        project.createExample(id: "demo:original")
        await project.waitUntilIdle()
        root.showJigsaw()
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        let part = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(part.editing)
        XCTAssertTrue(part.editsJigsawPart)
        part.chooseJigsawTool(.paint)
        part.escapeWorkspace()
        XCTAssertEqual(part.selectedPointerTool, .select)
        XCTAssertTrue(root.workshop.activeEditor === part)
        editing.perform { document, id in
            try await document.fill(.init(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await editing.waitForAction()
        let before = await editing.document.snapshot()
        let history = await editing.document.history()
        XCTAssertFalse(history.entries.isEmpty)
        try project.create(id: "demo:replacement")
        var replacement = try XCTUnwrap(project.project)
        let description = replacement.description
        replacement.description = "Pending replacement description"
        project.update(replacement, label: "Description")
        XCTAssertFalse(part.editsJigsawPart)
        XCTAssertFalse(part.canPickScene)
        XCTAssertNotNil(part.flyUnavailable)
        XCTAssertNotNil(WorkspaceCommand.individual.disabledReason(in: part))
        XCTAssertEqual(EditorCommand.undo.title(in: part), "Undo project change")
        XCTAssertTrue(EditorCommand.undo.enabled(in: part), EditorCommand.undo.disabledReason(in: part) ?? "")
        EditorCommand.undo.perform(in: part)
        XCTAssertEqual(project.project?.description, description)
        let after = await editing.document.snapshot()
        let currentHistory = await editing.document.history()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(currentHistory, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await root.shutdown()
    }

    func testInspectRefusesAnEmptyJigsawRoomAndIsolateReturnsToTheSameProjectWithoutAParentCycle() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let workshop = root.workshop
        let project = root.application.jigsaw
        let point = BlockPosition(x: 1, y: 0, z: 1)
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await editing.waitForAction()
        let before = await editing.document.snapshot()
        let history = await editing.document.history()
        let camera = root.cameraPresentation
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        root.openDataEditor()
        await editing.waitForDataChange()
        editing.objectModel.objectNBT = "{id:'minecraft:chest',CustomChest:123L,Items:[]}"
        editing.proposeNBT()
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        let preview = try XCTUnwrap(editing.preview)
        let draft = try XCTUnwrap(editing.pendingNBTDraft)
        let selection = editing.selectionRequest
        project.createExample(id: "demo:main")
        await project.waitUntilIdle()
        let projectRevision = project.revision
        root.showJigsaw()
        XCTAssertTrue(workshop.isJigsawRoom)
        XCTAssertNil(workshop.activeEditor)
        XCTAssertNotNil(WorkspaceCommand.individual.disabledReason(in: root))
        root.openIndividual()
        XCTAssertTrue(workshop.isJigsawRoom)
        XCTAssertTrue(project.shown)
        XCTAssertNil(root.activeDataContext)
        XCTAssertNil(root.toolWorkspace)
        root.openStructure()
        await workshop.waitUntilReady()
        let room = try XCTUnwrap(workshop.activeEditor)
        XCTAssertTrue(room.isIsolatedWorkspace)
        XCTAssertFalse(project.shown)
        room.escapeWorkspace()
        XCTAssertEqual(room.selectedPointerTool, .select)
        XCTAssertTrue(workshop.activeEditor === room)
        room.escapeWorkspace()
        XCTAssertTrue(workshop.isJigsawRoom)
        XCTAssertTrue(project.shown)
        XCTAssertNil(workshop.activeEditor)
        root.showIsolate()
        await workshop.waitUntilReady()
        XCTAssertTrue(workshop.activeEditor === room)
        room.showJigsaw()
        XCTAssertTrue(workshop.isJigsawRoom)
        XCTAssertNil(workshop.activeEditor)
        root.escapeWorkspace()
        XCTAssertFalse(workshop.isJigsawRoom)
        XCTAssertFalse(project.shown)
        XCTAssertNil(workshop.activeEditor)
        root.showIsolate()
        await workshop.waitUntilReady()
        XCTAssertTrue(workshop.activeEditor === room)
        room.showJigsaw()
        root.showIsolate()
        await workshop.waitUntilReady()
        XCTAssertTrue(workshop.activeEditor === room)
        room.escapeWorkspace()
        XCTAssertFalse(workshop.isJigsawRoom)
        XCTAssertFalse(project.shown)
        XCTAssertNil(workshop.activeEditor)
        let after = await editing.document.snapshot()
        let currentHistory = await editing.document.history()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(currentHistory, history)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(root.cameraPresentation, camera)
        XCTAssertEqual(project.revision, projectRevision)
        XCTAssertEqual(editing.preview?.selection, preview.selection)
        XCTAssertEqual(editing.pendingNBTDraft?.id, draft.id)
        XCTAssertEqual(editing.objectModel.objectNBT, draft.text)
        XCTAssertEqual(editing.selectionRequest, selection)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testSelectDataAndExistingIsolateKeepTheJigsawPartAndItsSaveOwner() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workshop = root.workshop
        let project = root.application.jigsaw
        let bytes = try Data(contentsOf: fixture.file)
        let file = fixture.root.appendingPathComponent("retained.nbt")
        try await workshop.create(fixture.value, to: file, newStructure: true, isolated: true, origin: root)
        let source = try XCTUnwrap(workshop.activeEditor)
        let editing = try XCTUnwrap(source.editing)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await editing.waitForAction()
        let sourceHistory = AsyncTestCheckpoint(await editing.document.history())
        let sourceView = AsyncTestCheckpoint(await editing.document.snapshot())
        let sourceCamera = AsyncTestCheckpoint(source.cameraPresentation)
        project.createExample(id: "demo:main")
        await project.waitUntilIdle()
        source.showWorld()
        root.showJigsaw()
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        let part = try XCTUnwrap(workshop.activeEditor)
        let partEditing = try XCTUnwrap(part.editing)
        XCTAssertFalse(part === source)
        partEditing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:emerald_block", properties: [:]), id: id)
        }
        await partEditing.waitForAction()
        partEditing.select(BlockSelection(point, point))
        await partEditing.waitForSelection()
        let partView = AsyncTestCheckpoint(await partEditing.document.snapshot())
        let partHistory = AsyncTestCheckpoint(await partEditing.document.history())
        let partCamera = AsyncTestCheckpoint(part.cameraPresentation)
        let projectID = project.identifier
        let partOwner = part.saveOwner
        guard case .jigsaw = partOwner else {
            XCTFail("The opened part must save through its project")
            await root.shutdown()
            return
        }
        project.graphExpanded = true
        part.openIndividual()
        await partEditing.waitForDataChange()
        XCTAssertTrue(workshop.isJigsawRoom)
        XCTAssertTrue(project.shown)
        XCTAssertFalse(project.graphExpanded)
        XCTAssertTrue(workshop.activeEditor === part)
        XCTAssertNil(part.toolWorkspace)
        XCTAssertEqual(part.activeDataContext?.target, .block)
        XCTAssertEqual(part.saveOwner, partOwner)
        project.graphExpanded = true
        part.showIsolate()
        await workshop.waitUntilReady()
        XCTAssertTrue(workshop.activeEditor === source)
        XCTAssertEqual(source.cameraPresentation, sourceCamera.value)
        source.showWorld()
        XCTAssertTrue(workshop.activeEditor === part)
        XCTAssertTrue(workshop.isJigsawRoom)
        XCTAssertTrue(project.shown)
        XCTAssertTrue(project.graphExpanded)
        XCTAssertEqual(part.saveOwner, partOwner)
        let sourceAfter = AsyncTestCheckpoint(await editing.document.snapshot())
        let sourceHistoryAfter = AsyncTestCheckpoint(await editing.document.history())
        XCTAssertEqual(sourceAfter.value.revision, sourceView.value.revision)
        XCTAssertEqual(sourceAfter.value.stateDigest, sourceView.value.stateDigest)
        XCTAssertEqual(sourceHistoryAfter.value, sourceHistory.value)
        XCTAssertEqual(source.cameraPresentation, sourceCamera.value)
        let partAfter = AsyncTestCheckpoint(await partEditing.document.snapshot())
        let partHistoryAfter = AsyncTestCheckpoint(await partEditing.document.history())
        XCTAssertEqual(partAfter.value.revision, partView.value.revision)
        XCTAssertEqual(partAfter.value.stateDigest, partView.value.stateDigest)
        XCTAssertEqual(partHistoryAfter.value, partHistory.value)
        XCTAssertEqual(part.cameraPresentation, partCamera.value)
        XCTAssertEqual(partEditing.selection, BlockSelection(point, point))
        XCTAssertTrue(partEditing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(project.identifier, projectID)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }
}
