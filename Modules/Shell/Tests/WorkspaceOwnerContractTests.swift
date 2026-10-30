import Document
import Formats
import Jigsaw
import WorldModel
import XCTest
@testable import Shell

@MainActor final class WorkspaceOwnerContractTests: XCTestCase {
    func testIndividualAndStructureLeaveAnEmptyJigsawRoomWithoutChangingItsSource() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let root = fixture.session,editing = try XCTUnwrap(root.editing),workshop = root.workshop,project = root.application.jigsaw
        let point = BlockPosition(x: 1,y: 0,z: 1)
        editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: .init(name: "minecraft:gold_block",properties: [:]),id: id) }
        await editing.waitForAction()
        let before = await editing.document.snapshot(),history = await editing.document.history(),camera = root.cameraPresentation
        project.createExample(id: "demo:main"); await project.waitUntilIdle()
        let projectRevision = project.revision
        for individual in [true,false] {
            root.showJigsaw()
            XCTAssertTrue(workshop.isJigsawRoom); XCTAssertNil(workshop.activeEditor)
            if individual { root.openIndividual(useSelection: false) } else { root.openStructure() }
            XCTAssertFalse(workshop.isJigsawRoom)
            XCTAssertFalse(project.shown)
            XCTAssertNil(workshop.activeEditor)
            if individual { XCTAssertEqual(root.toolWorkspace,.individual) } else { XCTAssertNil(root.toolWorkspace); XCTAssertTrue(root.showsScene) }
            root.showScene()
            XCTAssertEqual(root.editorMode,.select)
            let after = await editing.document.snapshot(),currentHistory = await editing.document.history()
            XCTAssertEqual(after.revision,before.revision); XCTAssertEqual(after.stateDigest,before.stateDigest)
            XCTAssertEqual(currentHistory,history); XCTAssertTrue(editing.statusModel.isDirty)
            XCTAssertEqual(root.cameraPresentation,camera)
            XCTAssertEqual(project.revision,projectRevision)
            XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        }
        await root.shutdown()
    }

    func testIndividualAndStructureKeepTheEditedPartAndItsSaveOwnerWhenTheGraphWasExpanded() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session,workshop = root.workshop,project = root.application.jigsaw
        let bytes = try Data(contentsOf: fixture.file),file = fixture.root.appendingPathComponent("retained.nbt")
        try await workshop.create(fixture.value,to: file,newStructure: true)
        let source = try XCTUnwrap(workshop.activeEditor),editing = try XCTUnwrap(source.editing),point = BlockPosition(x: 1,y: 0,z: 1)
        editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: .init(name: "minecraft:gold_block",properties: [:]),id: id) }
        await editing.waitForAction()
        let sourceHistory = AsyncTestCheckpoint(await editing.document.history()),sourceView = AsyncTestCheckpoint(await editing.document.snapshot()),sourceCamera = AsyncTestCheckpoint(source.cameraPresentation)
        project.createExample(id: "demo:main"); await project.waitUntilIdle()
        source.showJigsaw(); root.editJigsawPart("demo:start"); await root.application.jigsawCommandTask?.value
        let part = try XCTUnwrap(workshop.activeEditor),partEditing = try XCTUnwrap(part.editing)
        XCTAssertFalse(part === source)
        partEditing.perform { document,id in try await document.fill(BlockSelection(point,point),with: .init(name: "minecraft:emerald_block",properties: [:]),id: id) }
        await partEditing.waitForAction()
        partEditing.select(BlockSelection(point,point)); await partEditing.waitForSelection()
        let partView = AsyncTestCheckpoint(await partEditing.document.snapshot()),partHistory = AsyncTestCheckpoint(await partEditing.document.history()),partCamera = AsyncTestCheckpoint(part.cameraPresentation),projectID = project.identifier,partOwner = part.saveOwner
        guard case .jigsaw = partOwner else { XCTFail("The opened part must save through its project"); await root.shutdown(); return }
        for individual in [true,false] {
            project.graphExpanded = true
            if individual { part.openIndividual(); await part.individual.waitUntilIdle() } else { part.openStructure() }
            XCTAssertTrue(workshop.isJigsawRoom); XCTAssertTrue(project.shown)
            XCTAssertFalse(project.graphExpanded)
            XCTAssertTrue(workshop.activeEditor === part)
            XCTAssertEqual(part.saveOwner,partOwner)
            XCTAssertTrue(editing.statusModel.isDirty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            if individual {
                XCTAssertEqual(part.toolWorkspace,.individual)
                XCTAssertTrue(part.individual.isLive(in: part))
                XCTAssertEqual(part.individual.identifier,"minecraft:emerald_block")
            } else { XCTAssertNil(part.toolWorkspace); XCTAssertTrue(part.showsScene) }
            let sourceAfter = AsyncTestCheckpoint(await editing.document.snapshot()),sourceHistoryAfter = AsyncTestCheckpoint(await editing.document.history())
            XCTAssertEqual(sourceAfter.value.revision,sourceView.value.revision); XCTAssertEqual(sourceAfter.value.stateDigest,sourceView.value.stateDigest)
            XCTAssertEqual(sourceHistoryAfter.value,sourceHistory.value); XCTAssertEqual(source.cameraPresentation,sourceCamera.value)
            XCTAssertTrue(workshop.activeEditor === part); XCTAssertTrue(workshop.isJigsawRoom)
            let partAfter = AsyncTestCheckpoint(await partEditing.document.snapshot()),partHistoryAfter = AsyncTestCheckpoint(await partEditing.document.history())
            XCTAssertEqual(partAfter.value.revision,partView.value.revision); XCTAssertEqual(partAfter.value.stateDigest,partView.value.stateDigest)
            XCTAssertEqual(partHistoryAfter.value,partHistory.value); XCTAssertEqual(part.cameraPresentation,partCamera.value)
            XCTAssertTrue(partEditing.statusModel.isDirty)
            XCTAssertEqual(project.identifier,projectID)
            XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        }
        await root.shutdown()
    }
}
