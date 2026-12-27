import Assets
import DataEditing
import Document
import Editing
import Formats
import Foundation
import WorldModel
import XCTest

@testable import Shell

@MainActor final class InventoryCompatibilityWorkflowTests: XCTestCase {
    func testApplyRefusesANewCatalogItemAndKeepsTheDraftThroughSaveUntilACompatibleChoice() async throws {
        let catalog = try XCTUnwrap(CreativeCatalog.bundled(version: "26.3"))
        let choice = try XCTUnwrap(catalog.search.first { $0 == "minecraft:copper_nugget" })
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .inventory)
        await editing.waitForAction()
        let draft = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955, gameVersion: 3955)
        input.reconcile(entries: [:])
        input.chooseCatalogItem(choice)
        input.countText = "64"
        let before = try Data(contentsOf: fixture.file)
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        await editing.waitForAction()
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try Data(contentsOf: fixture.file), before)
        XCTAssertTrue(input.hasInputChanges)
        XCTAssertEqual(input.item, choice)
        XCTAssertEqual(input.countText, "64")
        let feedback = editing.statusModel.fileMessage
        XCTAssertTrue(feedback.contains("1.21.1"), feedback)
        XCTAssertTrue(feedback.contains(choice), feedback)
        let refused = await editing.document.status()
        XCTAssertFalse(refused.isDirty)
        XCTAssertFalse(refused.canUndo)
        input.chooseCatalogItem("minecraft:gold_ingot")
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        await editing.waitForAction()
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        await editing.waitForAcceptedWrites()
        let saved = try StructureFormat.read(fixture.file)
        let container = try XCTUnwrap(saved.objects.first { $0.position == point })
        XCTAssertEqual(container.data["Items"]?.items.first?["id"], .string("minecraft:gold_ingot"))
        XCTAssertEqual(container.data["Items"]?.items.first?["count"], .int(64))
        XCTAssertFalse(input.hasInputChanges)
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(undone.value.objects.first?.data["Items"]?.items, [])
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(redone.value.objects.first?.data["Items"]?.items.first?["id"], .string("minecraft:gold_ingot"))
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        await session.shutdown()
    }
}
