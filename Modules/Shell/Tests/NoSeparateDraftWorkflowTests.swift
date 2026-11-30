import AppKit
import DataEditing
import Document
import Editing
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NoSeparateDraftWorkflowTests: XCTestCase {
    func testChangingTargetsCannotRetainOrRestoreUnappliedFields() throws {
        let input = NBTEditInput()
        let first = NBTEditInput.Target.block(.zero)
        let second = NBTEditInput.Target.block(BlockPosition(x: 1, y: 0, z: 0))
        var value: NBTEditInput.Value? = input.install(first, revision: 0, text: "{Foreign:42L}", reload: false)
        weak let inventory = value?.inventory
        input.update(first, to: "{Foreign:43L}")
        let captured = try XCTUnwrap(input.capture(first))
        value = nil
        _ = input.install(second, revision: 0, text: "{Foreign:99L}", reload: false)
        XCTAssertNil(input.current(first))
        XCTAssertNil(inventory)
        XCTAssertFalse(input.matches(captured))
        let returned = input.install(first, revision: 0, text: "{Foreign:42L}", reload: false)
        XCTAssertEqual(returned.text, "{Foreign:42L}")
        XCTAssertFalse(returned.isDirty)
        input.deactivate()
        XCTAssertNil(input.current(first))
    }

    func testClosingPropertiesCancelsUnappliedInputWithoutMakingASavedOwner() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForAction()
        let original = editing.objectModel.objectNBT
        editing.objectModel.objectNBT = original.replacingOccurrences(of: "99L", with: "101L")
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertTrue(session.application.pendingChanges.isEmpty)
        session.closeDataEditor()
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        XCTAssertNil(editing.objectModel.dataInput.current(.block(point)))
        session.openDataEditor()
        await editing.waitForAction()
        XCTAssertEqual(editing.objectModel.objectNBT, original)
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        let menu = ApplicationMenu(session: session)
        let file = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu)
        XCTAssertNil(file.item(withTitle: "Review changes…"))
        await session.shutdown()
    }

    func testCommonCancelApplyUndoAndSaveUseTheSameDataOperation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForAction()
        let context = try XCTUnwrap(session.activeDataContext)
        let original = editing.objectModel.objectNBT
        editing.objectModel.objectNBT = original.replacingOccurrences(of: "99L", with: "101L")
        session.refreshDataPreview(context)
        await session.waitForDataPreview()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        XCTAssertFalse(editing.statusModel.isDirty)
        EditorCommand.cancel.perform(in: session)
        await session.waitForDataAcceptance()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        XCTAssertEqual(editing.objectModel.objectNBT, original)
        editing.objectModel.objectNBT = original.replacingOccurrences(of: "99L", with: "102L")
        session.refreshDataPreview(context)
        await session.waitForDataPreview()
        await editing.previewWork.wait()
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        let changed = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(changed.value.objects.first?.data["CustomChest"], .long(102))
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        session.closeDataEditor()
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(restored.value.objects.first?.data["CustomChest"], .long(99))
        XCTAssertFalse(editing.statusModel.isDirty)
        editing.redo()
        await editing.waitForAction()
        editing.save()
        await editing.waitForAcceptedWrites()
        XCTAssertFalse(editing.statusModel.isDirty)
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.objects.first?.data["CustomChest"], .long(102))
        await session.shutdown()
    }

    func testItemCopyCloseAndReplacementHaveNoHiddenOwnerOrDiscardGate() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let copy = try InventoryItemCopy.read(
            "{Items:[{Slot:0b,id:'minecraft:diamond',count:1,components:{'mod:exact':9007199254740993L}}]}",
            slot: 0, key: "Items", path: [], dataVersion: 3955)
        XCTAssertTrue(session.individual.editItemCopy(copy, source: "Chest", in: session))
        await session.individual.waitUntilIdle()
        let original = try XCTUnwrap(session.individual.draft)
        original.count.edit("bad")
        session.templateFieldsShown = false
        XCTAssertNil(session.individual.draft)
        XCTAssertTrue(session.application.pendingChanges.isEmpty)
        XCTAssertTrue(session.individual.editItemCopy(copy, source: "Chest", in: session))
        await session.individual.waitUntilIdle()
        let replacement = try XCTUnwrap(session.individual.draft)
        XCTAssertFalse(replacement === original)
        XCTAssertEqual(replacement.count.text, "1")
        XCTAssertEqual(try SNBT.decode(replacement.value.text)["Item"]?["components"]?["mod:exact"], .long(9_007_199_254_740_993))
        replacement.count.edit("17")
        session.individual.choose("minecraft:stone", kind: .item, in: session)
        await session.individual.waitUntilIdle()
        XCTAssertEqual(session.individual.draft?.identifier, "minecraft:stone")
        XCTAssertTrue(session.application.pendingChanges.isEmpty)
        await session.shutdown()
    }

    func testProfileNavigationCancelsLocalFieldsAndKeepsOnlyEditedFileData() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let player = try PlayerSaveScenario(nested: false, rich: true)
        defer { player.remove() }
        let second = player.file.deletingLastPathComponent().appendingPathComponent("87654321-4321-4321-4321-cba987654321.dat")
        try player.original.write(to: second)
        await fixture.open()
        let session = fixture.session
        session.players.world = player.world
        await session.players.loadIfNeeded()
        let selectedFirst = await session.players.choose(player.player.id)
        XCTAssertTrue(selectedFirst)
        let other = try XCTUnwrap(session.players.profiles.first { $0.id != player.player.id })
        let pending = session.players.inventoryInput(for: player.player.id)
        let slot = pending.editor(key: "Inventory", path: [], dataVersion: 3955)
        slot.choose(3, entries: [3: try XCTUnwrap(player.player.player["Inventory"]?.items.first)])
        slot.countText = "bad"
        XCTAssertTrue(pending.hasChanges)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        let selectedOther = await session.players.choose(other.id)
        XCTAssertTrue(selectedOther)
        XCTAssertFalse(pending.hasChanges)
        XCTAssertNil(session.players.inventoryInputs[player.player.id])
        let returned = await session.players.choose(player.player.id)
        XCTAssertTrue(returned)
        XCTAssertFalse(session.players.inventoryInput(for: player.player.id).hasChanges)
        session.players.text = try SNBT.encode(player.updated)
        try await session.players.acceptInventoryInput(for: player.player.id)
        XCTAssertTrue(session.players.hasUnsavedChanges)
        session.openPlayerDataEditor()
        session.closeDataEditor()
        XCTAssertTrue(session.players.hasUnsavedChanges)
        let saved = await session.players.save()
        XCTAssertTrue(saved)
        try player.verify()
        XCTAssertEqual(try Data(contentsOf: second), player.original)
        await session.shutdown()
    }
}
