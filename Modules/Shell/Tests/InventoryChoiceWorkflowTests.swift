import DataEditing
import Document
import Editing
import Formats
import Observation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class InventoryChoiceWorkflowTests: XCTestCase {
    func testCorrectingInventoryInputClearsItsRefusalAndKeepsTheSlotThroughApply() async throws {
        for preview in [false, true] {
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
            let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
            input.choose(16, entries: [:])
            input.item = "minecraft:diamond"
            input.countText = "many"
            EditorCommand.apply.perform(in: session)
            await session.waitForDataAcceptance()
            XCTAssertTrue(editing.statusModel.fileMessage.contains("Enter a whole number"))
            input.countText = "6"
            if preview {
                editing.proposeNBT()
                await editing.waitForAction()
                XCTAssertNotNil(editing.preview)
                editing.apply()
                await editing.waitForAction()
            } else {
                session.applyDataEditorChanges(try XCTUnwrap(session.activeDataContext))
                await session.waitForDataAcceptance()
            }
            XCTAssertEqual(editing.statusModel.fileMessage, "")
            editing.inspectBlock(reload: false)
            await editing.waitForAction()
            let refreshed = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
            let next = refreshed.inventory.editor(key: "Items", path: [], dataVersion: 3955)
            let entries = Dictionary(uniqueKeysWithValues: try InventoryEditing.items(SNBT.decode(refreshed.text)).map { ($0["Slot"]!.integer!, $0) })
            next.reconcile(entries: entries)
            XCTAssertEqual(next.selected, 16)
            XCTAssertEqual(next.item, "minecraft:diamond")
            XCTAssertEqual(next.count, 6)
            editing.statusModel.fileMessage = "Injected file write failure"
            next.countText = "7"
            session.applyDataEditorChanges(try XCTUnwrap(session.activeDataContext))
            await session.waitForDataAcceptance()
            XCTAssertEqual(editing.statusModel.fileMessage, "Injected file write failure")
            await session.shutdown()
        }
    }

    func testChoosingStoneOneInAnEmptyChestSavesWithoutUpdateAndUndoesAsOneAction() async throws {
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
        let source = try Data(contentsOf: fixture.file)
        let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        input.reconcile(entries: [:])
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        input.item = "minecraft:stone"
        XCTAssertEqual(input.count, 1)
        XCTAssertTrue(input.hasInputChanges)
        XCTAssertFalse(session.exit.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        let saved = try XCTUnwrap(StructureFormat.read(fixture.file).objects.first { $0.position == point })
        XCTAssertEqual(saved.data["Items"]?.items.count, 1)
        XCTAssertEqual(saved.data["Items"]?.items.first?["id"], .string("minecraft:stone"))
        XCTAssertEqual(saved.data["Items"]?.items.first?["count"], .int(1))
        XCTAssertEqual(saved.data["CustomChest"], .long(99))
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        XCTAssertFalse(editing.hasUnsavedChanges, editing.statusModel.fileMessage)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        let undoStarted = expectation(description: "Undo disables the inspector")
        withObservationTracking {
            _ = editing.busy
        } onChange: {
            undoStarted.fulfill()
        }
        editing.undo()
        XCTAssertTrue(editing.busy)
        let undoFinished = expectation(description: "Undo lets the inspector refresh")
        withObservationTracking {
            _ = editing.busy
        } onChange: {
            undoFinished.fulfill()
        }
        await editing.waitForAction()
        await fulfillment(of: [undoStarted, undoFinished], timeout: 1)
        XCTAssertFalse(editing.busy)
        XCTAssertEqual(editing.statusModel.fileMessage, "")
        let undone = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(undone.value.objects.first?.data["Items"]?.items, [])
        XCTAssertEqual(undone.value.objects.first?.data["CustomChest"], .long(99))
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["Items"]?.items, [])
        let pending = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        let nextInput = pending.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        nextInput.reconcile(entries: [:])
        nextInput.item = "minecraft:diamond"
        editing.redo()
        await editing.waitForAction()
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        XCTAssertEqual(nextInput.item, "minecraft:diamond")
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        let redone = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(redone.value.objects.first?.data["Items"]?.items.first?["id"], .string("minecraft:stone"))
        XCTAssertEqual(redone.value.objects.first?.data["Items"]?.items.first?["count"], .int(1))
        XCTAssertFalse(editing.statusModel.canRedo)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        await session.shutdown()
    }

    func testChoosingAnItemInAnEmptyPlayerSlotSavesThroughTheProfileOwner() async throws {
        for nested in [false, true] {
            let scenario = try PlayerSaveScenario(nested: nested, rich: true)
            defer { scenario.remove() }
            let players = PlayerSession()
            players.world = scenario.world
            await players.reload()
            await players.choose(scenario.player.id)
            let original = try SNBT.decode(players.text)
            let entries = Dictionary(uniqueKeysWithValues: try InventoryEditing.items(original, key: "Inventory").map { ($0["Slot"]!.integer!, $0) })
            let slot = try XCTUnwrap((0..<36).first { entries[$0] == nil })
            let input = players.inventoryInput(for: scenario.player.id).editor(key: "Inventory", path: [], dataVersion: 3955)
            input.choose(slot, entries: entries)
            XCTAssertEqual(input.item, "")
            XCTAssertFalse(players.hasUnsavedChanges)
            input.item = "minecraft:stone"
            XCTAssertTrue(input.hasInputChanges)
            XCTAssertFalse(players.hasUnsavedChanges)
            if nested {
                try await players.saveAll()
                XCTAssertEqual(try XCTUnwrap(PlayerStorage.list(scenario.world).first).player, scenario.player.player)
                XCTAssertTrue(input.hasInputChanges)
                try await players.acceptInventoryInput(for: scenario.player.id)
                XCTAssertTrue(players.hasUnsavedChanges)
                try await players.saveAll()
            } else {
                let saved = await players.save()
                XCTAssertTrue(saved, players.status)
            }
            let expected = try InventoryEditing.update(
                scenario.player.player, slot: slot, item: "minecraft:stone", count: 1, dataVersion: 3955, key: "Inventory")
            let saved = try XCTUnwrap(PlayerStorage.list(scenario.world).first)
            XCTAssertEqual(saved.player, expected)
            XCTAssertEqual(saved.root["CustomRoot"], scenario.player.root["CustomRoot"])
            XCTAssertFalse(players.hasUnsavedChanges)
            XCTAssertFalse(input.hasInputChanges)
        }
    }
}
