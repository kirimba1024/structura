import Assets
import Concurrency
import DataEditing
import DataUI
import Formats
import MapsCore
import Meshing
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class InventoryItemWorkflowTests: XCTestCase {
    private enum Surface: CaseIterable { case workspace, isolated }
    func testItemCopyWithoutTheOwnerSelectionExplainsHowToRetry() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.dataEditor)
        let data = DataWorkspace(session: session, editing: editing, players: session.players, context: context)
        editing.clear()
        XCTAssertNil(editing.selectionRequest)
        do {
            _ = try await data.itemCopyBaseline()
            XCTFail("Item copy accepted a missing owner selection")
        } catch is CancellationError {
            XCTFail("Missing selection was treated as cancellation")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Select the inventory owner again"))
        }
        await session.shutdown()
    }

    func testChestItemCopyUsesTheUnappliedDraftPlacesAndUndoesWithoutChangingTheChest() async throws {
        for surface in Surface.allCases { try await chestItemCopy(surface: surface) }
    }

    private func chestItemCopy(surface: Surface) async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let stored: NBT = .compound([
            "Slot": .byte(0), "id": .string("minecraft:diamond_sword"), "count": .int(2),
            "components": .compound(["mod:custom": .long(9_007_199_254_740_993), "mod:empty": .list(type: 8, [])]),
        ])
        let chest = try NBTPath(components: [.key("Items")]).replacing(in: fixture.value.objects[0].data, with: .list(type: 10, [stored]))
        let value = fixture.value
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: value.indices,
                objects: [BlockEntity(position: value.objects[0].position, data: chest)], entities: value.entities), to: fixture.file)
        let originalFile = try Data(contentsOf: fixture.file)
        let namedFile = fixture.root.appendingPathComponent("source — Structura.nbt")
        try originalFile.write(to: namedFile)
        fixture.session.open(namedFile)
        await fixture.session.waitForOpening()
        let parent = fixture.session
        let individual = parent.individual
        var session = parent
        var editing = try XCTUnwrap(parent.editing)
        var point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        if surface == .isolated {
            session.isolateSelection()
            await parent.workshop.waitUntilReady()
            session = try XCTUnwrap(parent.workshop.activeEditor)
            editing = try XCTUnwrap(session.editing)
            point = .zero
        }
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.activeDataContext)
        if surface == .isolated {
            XCTAssertTrue(session.isIsolatedWorkspace)
            XCTAssertNotNil(editing.isolation)
        }
        let name = surface == .isolated ? "Isolated selection.nbt" : namedFile.lastPathComponent
        XCTAssertEqual(session.documentName, name)
        XCTAssertEqual(session.title, name + " — Structura")
        XCTAssertEqual(context.source(in: session), "Structure · " + name)
        let inspected = editing.objectModel.objectNBT
        XCTAssertFalse(inspected.isEmpty, "\(surface): wait for the inspected block NBT before copying")
        let stack = try NBTPath(components: [.key("count")]).replacing(in: stored, with: .int(1))
        let root = try NBTPath(components: [.key("Items")]).replacing(in: SNBT.decode(inspected), with: .list(type: 10, [stack]))
        editing.objectModel.objectNBT = try SNBT.encode(root)
        let inputSource = editing.objectModel.objectNBT
        let data = DataWorkspace(session: session, editing: editing, players: session.players, context: context)
        let host = NSHostingView(rootView: data)
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        host.layoutSubtreeIfNeeded()
        defer { host.removeFromSuperview() }
        let slot = InventorySlotSession(worker: editing.files)
        slot.choose(0, entries: [0: stack])
        slot.countText = "7"
        slot.copyItem(
            source: inputSource, key: "Items", path: [], dataVersion: 3955, baseline: data.itemCopyBaseline,
            current: { editing.objectModel.objectNBT }, updateSource: { editing.objectModel.objectNBT = $0 }, accept: data.copyItem)
        await slot.waitUntilIdle()
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft, slot.message)
        let source = try XCTUnwrap(editing.objectModel.drafts.current(.block(point))).text
        XCTAssertTrue(draft.source.contains(name))
        XCTAssertTrue(draft.source.hasSuffix("Items[0]"))
        XCTAssertTrue(draft.source.contains("\(point.x), \(point.y), \(point.z)"))
        XCTAssertEqual(try SNBT.decode(source)["Items"]?.items.first?["count"], .int(7))
        XCTAssertTrue(editing.objectModel.drafts.isDirty)
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(editing.preview)
        XCTAssertFalse(EditorCommand.apply.enabled(in: session))
        EditorCommand.cancel.perform(in: session)
        XCTAssertFalse(session.templateFieldsShown)
        XCTAssertTrue(individual.draft === draft)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(editing.objectModel.drafts.current(.block(point))?.text, source)
        session.openTemplateFields()
        individual.place(in: session)
        await individual.waitUntilIdle()
        editing.setPlacementCoordinate(.x, to: 9.25)
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(9.25, 1, 4.5)))
        editing.apply()
        await editing.waitForAction()
        let after = try await editing.document.column(point.column)
        let item = try XCTUnwrap(after?.entities.first { $0.id == "minecraft:item" })
        XCTAssertEqual(item.position, SIMD3(9.25, 1, 4.5))
        XCTAssertEqual(item.data["Item"]?["components"], stack["components"])
        XCTAssertEqual(item.data["Item"]?["count"], .int(7))
        XCTAssertNil(item.data["Item"]?["Slot"])
        XCTAssertEqual(after?.blockEntities.first?.data["Items"]?.items, [stored])
        let contentHistory = await editing.document.history()
        XCTAssertEqual(contentHistory.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(point.column)
        XCTAssertFalse(undone?.entities.contains { $0.id == "minecraft:item" } == true)
        XCTAssertEqual(editing.objectModel.drafts.current(.block(point))?.text, source)
        XCTAssertEqual(try Data(contentsOf: fixture.file), originalFile)
        XCTAssertEqual(try Data(contentsOf: namedFile), originalFile)
        await parent.shutdown()
    }

    func testItemCopyCanBeEditedAfterTheOwnerPreviewWithoutApplyingOrReplacingIt() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.activeDataContext)
        let data = DataWorkspace(session: session, editing: editing, players: session.players, context: context)
        let stack: NBT = .compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(2)])
        editing.objectModel.objectNBT = try SNBT.encode(
            NBTPath(components: [.key("Items")]).replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .list(type: 10, [stack])))
        editing.proposeNBT()
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        let preview = try XCTUnwrap(editing.preview)
        let ownerDraft = try XCTUnwrap(editing.pendingNBTDraft)
        let source = editing.objectModel.objectNBT
        let revision = editing.documentRevision
        let history = editing.statusModel.history
        let bytes = try Data(contentsOf: fixture.file)
        let slot = InventorySlotSession(worker: editing.files)
        slot.choose(0, entries: [0: stack])
        slot.copyItem(
            source: source, key: "Items", path: [], dataVersion: 3955, baseline: data.itemCopyBaseline,
            current: { editing.objectModel.objectNBT }, accept: data.copyItem)
        await slot.waitUntilIdle()
        await session.individual.waitUntilIdle()
        let draft = try XCTUnwrap(session.individual.draft, slot.message)
        XCTAssertTrue(session.templateFieldsShown)
        draft.count.edit("7")
        session.individual.refresh(in: session)
        await session.individual.waitUntilIdle()
        XCTAssertTrue(draft.previewIsCurrent)
        XCTAssertEqual(try draft.value.clipboard().entities?.first?["Item"]?["count"], .int(7))
        XCTAssertFalse(session.individual.canPlace(in: session))
        session.individual.place(in: session)
        await session.individual.waitUntilIdle()
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertEqual(editing.preview?.selection, preview.selection)
        XCTAssertEqual(editing.pendingNBTDraft?.id, ownerDraft.id)
        XCTAssertEqual(editing.pendingNBTDraft?.text, ownerDraft.text)
        XCTAssertEqual(editing.objectModel.objectNBT, source)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        session.escapeWorkspace()
        XCTAssertFalse(session.templateFieldsShown)
        XCTAssertNotNil(editing.preview)
        await session.shutdown()
    }

    func testPlayerEnderItemCopyKeepsItsDataContextWithoutSavingTheProfile() async throws {
        for selected in [false, true] { try await playerItemCopy(selected: selected) }
    }

    private func playerItemCopy(selected: Bool) async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("drafts").path]))
        let materials = try await Task.detached { try TestResources.materials() }.value
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        await session.players.choose(scenario.player.id)
        if selected {
            session.showPlayer(try XCTUnwrap(session.players.selected))
            await session.waitForPlayerGeometry()
            session.scenePlayer.selectDisplayed(editing: editing)
            XCTAssertEqual(session.scenePlayer.selected?.id, scenario.player.id)
        }
        session.openPlayerDataEditor(tab: .inventory, inventoryKey: "EnderItems")
        let context = try XCTUnwrap(session.activeDataContext)
        XCTAssertEqual(session.scenePlayer.selected?.id, selected ? scenario.player.id : nil)
        let data = DataWorkspace(session: session, editing: editing, players: session.players, context: context)
        let text = session.players.text
        let stack = try XCTUnwrap(SNBT.decode(text)["EnderItems"]?.items.first)
        let slot = InventorySlotSession(worker: session.players.worker)
        slot.choose(4, entries: [4: stack])
        slot.countText = "7"
        slot.copyItem(
            source: text, key: "EnderItems", path: [], dataVersion: 3955, baseline: data.itemCopyBaseline,
            current: { session.players.text }, updateSource: { session.players.text = $0 }, accept: data.copyItem)
        await slot.waitUntilIdle()
        await session.individual.waitUntilIdle()
        let draft = try XCTUnwrap(session.individual.draft, slot.message)
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(try draft.value.clipboard().entities?.first?["Item"]?["count"], .int(7))
        XCTAssertTrue(draft.source.contains(scenario.file.lastPathComponent))
        XCTAssertTrue(draft.source.hasSuffix("EnderItems[0]"))
        XCTAssertEqual(try SNBT.decode(session.players.text)["EnderItems"]?.items.first?["count"], .int(7))
        XCTAssertEqual(session.players.selected?.player["EnderItems"]?.items.first?["count"], .int(11))
        XCTAssertTrue(session.players.hasUnacceptedInput)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        XCTAssertTrue(session.individual.canPlace(in: session))
        await session.shutdown()
    }

    func testEmbeddedItemCopyRejectsALateResultAfterChangingTheActiveContext() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.activeDataContext)
        let data = DataWorkspace(session: session, editing: editing, players: session.players, context: context)
        let stack: NBT = .compound(["Slot": .byte(0), "id": .string("minecraft:stone"), "count": .int(2)])
        editing.objectModel.objectNBT = try SNBT.encode(
            NBTPath(components: [.key("Items")]).replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .list(type: 10, [stack])))
        let source = editing.objectModel.objectNBT
        let original = try Data(contentsOf: fixture.file)
        let worker = WorkPool(name: "Held embedded item copy", count: 1)
        let slot = InventorySlotSession(worker: worker)
        slot.choose(0, entries: [0: stack])
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Item copy worker held")
        defer { gate.signal() }
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        slot.copyItem(
            source: source, key: "Items", path: [], dataVersion: 3955, baseline: data.itemCopyBaseline,
            current: { editing.objectModel.objectNBT }, accept: data.copyItem)
        for _ in 0..<1000 where worker.outstanding < 2 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertGreaterThan(worker.outstanding, 1)
        session.openDataEditor(tab: .inventory)
        let current = try XCTUnwrap(session.activeDataContext)
        XCTAssertNotEqual(current.id, context.id)
        gate.signal()
        _ = try await holding.value
        await slot.waitUntilIdle()
        await editing.waitForAction()
        XCTAssertNil(session.individual.draft)
        XCTAssertTrue(slot.message.contains("no longer active"), slot.message)
        XCTAssertEqual(session.activeDataContext?.id, current.id)
        XCTAssertEqual(editing.objectModel.objectNBT, source)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }
}
