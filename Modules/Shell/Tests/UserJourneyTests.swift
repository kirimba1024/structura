import DataEditing
import Formats
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class UserJourneyTests: XCTestCase {
    func testLatePlacementKeepsNewerCountInputAndStaysInIndividual() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        draft.count.edit("7")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Place held before count validation")
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        individual.place(in: session)
        draft.count.edit("9")
        gate.signal()
        _ = try await holding.value
        await individual.waitUntilIdle()
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(draft.count.text, "9")
        XCTAssertEqual(try SNBT.decode(draft.value.text)["Item"]?["count"], .int(1))
        individual.place(in: session)
        await individual.waitUntilIdle()
        XCTAssertEqual(editing.placement.stamp?.clipboard.entities?.first?["Item"]?["count"], .int(9))
        await session.shutdown()
    }

    func testEmptyNewStructureStaysInMemoryUntilItsFirstSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        fixture.session.workshop.createEmpty()
        await fixture.session.workshop.waitUntilReady()
        let session = try XCTUnwrap(fixture.session.workshop.editor)
        let editing = try XCTUnwrap(session.editing)
        let canCloseWithoutDecision = await session.confirmClose()
        XCTAssertTrue(canCloseWithoutDecision)
        let temporaryPath = try XCTUnwrap(editing.structure?.file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryPath.path))
        XCTAssertTrue(editing.isNewStructure)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertTrue(EditorCommand.save.enabled(in: session))
        let chosen = fixture.root.appendingPathComponent("New empty.nbt")
        try await editing.saveAccepted(refreshView: false, destination: chosen)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(try StructureFormat.read(chosen).size, SIMD3(8, 8, 8))
        XCTAssertFalse(editing.statusModel.canUndo)
        await fixture.session.shutdown()
    }

    func testPlaceUsesPendingCountAndRejectsInvalidTextWithoutLeavingForm() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        draft.count.edit("bad")
        individual.place(in: session)
        await individual.waitUntilIdle()
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(draft.count.text, "bad")
        XCTAssertTrue(individual.message.contains("1 to 99"))
        draft.count.edit("9")
        individual.place(in: session)
        await individual.waitUntilIdle()
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(editing.placement.stamp?.clipboard.entities?.first?["Item"]?["count"], .int(9))
        XCTAssertFalse(draft.count.hasChanges)
        XCTAssertTrue(editing.canPaintStructure)
        editing.setApplyImmediately(false)
        editing.stamp(fixture.ray(2.5))
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testNewStructureFirstSaveRetainsIdentityUndoRedoAndNewFileOnReopen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.workshop.createEmpty()
        await root.workshop.waitUntilReady()
        let session = try XCTUnwrap(root.workshop.editor)
        let editing = try XCTUnwrap(session.editing, session.details)
        let document = editing.document
        let internalFile = try XCTUnwrap(editing.structure?.file)
        let destination = fixture.root.appendingPathComponent("My structure.nbt")
        XCTAssertTrue(editing.hasUnsavedChanges)
        _ = try await document.fill(BlockSelection(.zero, .zero), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        let next = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await document.fill(BlockSelection(next, next), with: BlockState(name: "minecraft:diamond_block", properties: [:]), id: UUID())
        _ = try await document.undo(id: UUID())
        await editing.refreshStatus()
        let history = editing.statusModel.history
        try await editing.saveAccepted(refreshView: false, destination: destination)
        XCTAssertTrue(session.editing === editing)
        XCTAssertTrue(editing.document === document)
        XCTAssertFalse(editing.isNewStructure)
        XCTAssertFalse(editing.hasUnsavedChanges)
        let savedLocation = await document.persistence?.url
        XCTAssertEqual(editing.structure?.file, destination)
        XCTAssertEqual(savedLocation, destination)
        XCTAssertTrue(session.title.contains("My structure.nbt"))
        XCTAssertEqual(editing.statusModel.history.entries.count, history.entries.count)
        XCTAssertTrue(editing.statusModel.canRedo)
        XCTAssertEqual(try StructureFormat.read(destination).state(.zero)?.name, "minecraft:gold_block")
        XCTAssertFalse(FileManager.default.fileExists(atPath: internalFile.path))
        editing.redo()
        await editing.waitForAction()
        try await editing.saveAccepted(refreshView: false)
        XCTAssertEqual(try StructureFormat.read(destination).state(next)?.name, "minecraft:diamond_block")
        await root.shutdown()
        let reopened = DocumentSession(options: root.options)
        reopened.open(destination)
        await reopened.waitForOpening()
        let restored = try XCTUnwrap(reopened.editing, reopened.details)
        XCTAssertTrue(restored.statusModel.history.entries.isEmpty)
        XCTAssertFalse(restored.statusModel.canUndo)
        XCTAssertFalse(restored.statusModel.canRedo)
        XCTAssertFalse(restored.statusModel.isDirty)
        let column = try await restored.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(1, 0, 0).name, "minecraft:diamond_block")
        await reopened.shutdown()
    }

    func testCancelledAndFailedFirstSaveKeepUntitledStructureAndHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        fixture.session.workshop.createEmpty()
        await fixture.session.workshop.waitUntilReady()
        let session = try XCTUnwrap(fixture.session.workshop.editor)
        let editing = try XCTUnwrap(session.editing)
        let original = editing.structure?.file
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        await editing.refreshStatus()
        do {
            try await editing.saveAccepted()
            XCTFail("A panel without a window must cancel")
        } catch { XCTAssertTrue(error is CancellationError) }
        let badFile = fixture.file.appendingPathComponent("destination.nbt")
        do {
            try await editing.saveAccepted(destination: badFile)
            XCTFail("Cannot save below a file")
        } catch {}
        XCTAssertEqual(editing.structure?.file, original)
        XCTAssertTrue(editing.isNewStructure)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertTrue(editing.statusModel.canUndo)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"], .long(99))
        await fixture.session.shutdown()
    }

    func testPointerToolAlwaysReturnsToSceneAndCursor() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.startLooking()
        session.openTools(.blocks)
        session.choosePointerTool(.paint)
        XCTAssertEqual(editing.brushModel.pointerTool, .paint)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertFalse(session.input.prefersLook)
        session.startLooking()
        session.choosePointerTool(.erase)
        XCTAssertEqual(editing.brushModel.pointerTool, .erase)
        XCTAssertFalse(session.input.prefersLook)
        await session.shutdown()
    }
}
