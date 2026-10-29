import DataEditing
import Concurrency
import TestSupport
import DataUI
import Voxel
import Meshing
import MapsCore
import WorldModel
import Formats
import Assets
@testable import WorldModel
import SwiftUI
import XCTest
@testable import Shell

@MainActor final class InventoryItemWorkflowTests: XCTestCase {
    private enum Surface: CaseIterable { case workspace,expanded,individual }
    func testItemCopyWithoutTheOwnerSelectionExplainsHowToRetry() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        editing.choose(BlockPosition(x: 5,y: 1,z: 5),extending: false)
        await editing.settleCurrentAction()
        session.openDataEditor()
        await editing.waitForAction()
        let context = try XCTUnwrap(session.dataEditor)
        let data = DataWorkspace(session: session,editing: editing,players: session.players,context: context)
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
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        let stored: NBT = .compound(["Slot":.byte(0),"id":.string("minecraft:diamond_sword"),"count":.int(2),
            "components":.compound(["mod:custom":.long(9_007_199_254_740_993),"mod:empty":.list(type: 8,[])])])
        let chest = try NBTPath(components: [.key("Items")]).replacing(in: fixture.value.objects[0].data,with: .list(type: 10,[stored]))
        let value = fixture.value
        try StructureFormat.write(BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: value.palette,indices: value.indices,
            objects: [BlockEntity(position: value.objects[0].position,data: chest)],entities: value.entities),to: fixture.file)
        let originalFile = try Data(contentsOf: fixture.file)
        let namedFile = fixture.root.appendingPathComponent("source — Structura.nbt")
        try originalFile.write(to: namedFile)
        fixture.session.open(namedFile); await fixture.session.waitForOpening()
        let parent = fixture.session,individual = parent.individual
        var session = parent,editing = try XCTUnwrap(parent.editing)
        var point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false)
        await editing.waitForSelection()
        if surface == .individual {
            session.openIndividual(); await individual.waitUntilIdle(); individual.editorShown = true
        } else {
            if surface == .expanded {
                session.openModelStudy(); await parent.workshop.waitUntilReady()
                session = try XCTUnwrap(parent.workshop.activeEditor)
                editing = try XCTUnwrap(session.editing)
                point = .zero
            }
            session.openDataEditor(tab: .inventory)
        }
        await editing.waitForAction()
        let context = try XCTUnwrap(session.activeDataContext)
        if surface == .expanded { XCTAssertTrue(session.isIsolatedWorkspace); XCTAssertNotNil(editing.isolation) }
        let name = surface == .expanded ? "Isolated selection.nbt" : namedFile.lastPathComponent
        XCTAssertEqual(session.documentName,name)
        XCTAssertEqual(session.title,name+" — Structura")
        XCTAssertEqual(context.source(in: session),"Structure · "+name)
        let inspected = editing.objectModel.objectNBT
        XCTAssertFalse(inspected.isEmpty,"\(surface): wait for the inspected block NBT before copying")
        let stack = try NBTPath(components: [.key("count")]).replacing(in: stored,with: .int(1))
        let root = try NBTPath(components: [.key("Items")]).replacing(in: SNBT.decode(inspected),with: .list(type: 10,[stack]))
        editing.objectModel.objectNBT = try SNBT.encode(root)
        let inputSource = editing.objectModel.objectNBT
        let data = DataWorkspace(session: session,editing: editing,players: session.players,context: context)
        let slot = InventorySlotSession(worker: editing.files)
        slot.choose(0,entries: [0:stack])
        slot.countText = "7"
        slot.copyItem(source: inputSource,key: "Items",path: [],dataVersion: 3955,baseline: data.itemCopyBaseline,
            current: { editing.objectModel.objectNBT },updateSource: { editing.objectModel.objectNBT = $0 },accept: data.copyItem)
        await slot.waitUntilIdle(); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft,slot.message)
        let source = try XCTUnwrap(editing.objectModel.drafts.current(.block(point))).text
        XCTAssertTrue(draft.source.contains(name)); XCTAssertTrue(draft.source.hasSuffix("Items[0]"))
        XCTAssertTrue(draft.source.contains("\(point.x), \(point.y), \(point.z)"))
        XCTAssertEqual(try SNBT.decode(source)["Items"]?.items.first?["count"],.int(7))
        XCTAssertTrue(editing.objectModel.drafts.isDirty)
        XCTAssertNil(individual.context)
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(9.25,1,4.5)))
        editing.apply(); await editing.waitForAction()
        let after = try await editing.document.column(point.column)
        let item = try XCTUnwrap(after?.entities.first { $0.id == "minecraft:item" })
        XCTAssertEqual(item.position,SIMD3(9.25,1,4.5)); XCTAssertEqual(item.data["Item"]?["components"],stack["components"])
        XCTAssertEqual(item.data["Item"]?["count"],.int(7))
        XCTAssertNil(item.data["Item"]?["Slot"])
        XCTAssertEqual(after?.blockEntities.first?.data["Items"]?.items,[stored])
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        editing.undo(); await editing.waitForAction()
        let undone = try await editing.document.column(point.column)
        XCTAssertFalse(undone?.entities.contains { $0.id == "minecraft:item" } == true)
        XCTAssertEqual(editing.objectModel.drafts.current(.block(point))?.text,source)
        XCTAssertEqual(try Data(contentsOf: fixture.file),originalFile)
        XCTAssertEqual(try Data(contentsOf: namedFile),originalFile)
        await parent.shutdown()
    }

    func testPlayerEnderItemCopyOpensIndividualWithoutSavingTheProfile() async throws {
        for surface in Surface.allCases { try await playerItemCopy(surface: surface) }
    }

    private func playerItemCopy(surface: Surface) async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",scenario.world.appendingPathComponent("drafts").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        session.open(scenario.world,preparedMaterials: materials); await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing,session.details)
        await session.players.loadIfNeeded(); await session.players.choose(scenario.player.id)
        if surface == .individual {
            session.openIndividual(useSelection: false)
            session.individual.selectPlayer(scenario.player.id,in: session)
            await session.individual.waitUntilIdle()
            session.individual.editorShown = true
        } else {
            if surface == .expanded { session.openModelStudy() }
            session.openPlayerDataEditor(tab: .inventory,inventoryKey: "EnderItems")
        }
        let context = try XCTUnwrap(session.activeDataContext)
        if surface == .expanded { XCTAssertTrue(session.modelStudyShown) }
        let data = DataWorkspace(session: session,editing: editing,players: session.players,context: context)
        let text = session.players.text,stack = try XCTUnwrap(SNBT.decode(text)["EnderItems"]?.items.first)
        let slot = InventorySlotSession(worker: session.players.worker)
        slot.choose(4,entries: [4:stack])
        slot.countText = "7"
        slot.copyItem(source: text,key: "EnderItems",path: [],dataVersion: 3955,baseline: data.itemCopyBaseline,
            current: { session.players.text },updateSource: { session.players.text = $0 },accept: data.copyItem)
        await slot.waitUntilIdle(); await session.individual.waitUntilIdle()
        let draft = try XCTUnwrap(session.individual.draft,slot.message)
        XCTAssertEqual(session.toolWorkspace,.individual); XCTAssertNil(session.dataEditor)
        XCTAssertEqual(try draft.value.clipboard().entities?.first?["Item"]?["count"],.int(7))
        XCTAssertTrue(draft.source.contains(scenario.file.lastPathComponent)); XCTAssertTrue(draft.source.hasSuffix("EnderItems[0]"))
        XCTAssertEqual(try SNBT.decode(session.players.text)["EnderItems"]?.items.first?["count"],.int(7))
        XCTAssertEqual(session.players.selected?.player["EnderItems"]?.items.first?["count"],.int(11))
        XCTAssertTrue(session.players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file),scenario.original)
        XCTAssertTrue(session.individual.canPlace(in: session))
        await session.shutdown()
    }

    func testEmbeddedItemCopyRejectsALateResultAfterChangingTheActiveContext() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        editing.choose(BlockPosition(x: 5,y: 1,z: 5),extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .inventory); await editing.waitForAction()
        let context = try XCTUnwrap(session.activeDataContext)
        let data = DataWorkspace(session: session,editing: editing,players: session.players,context: context)
        let stack: NBT = .compound(["Slot":.byte(0),"id":.string("minecraft:stone"),"count":.int(2)])
        editing.objectModel.objectNBT = try SNBT.encode(NBTPath(components: [.key("Items")]).replacing(in: SNBT.decode(editing.objectModel.objectNBT),with: .list(type: 10,[stack])))
        let source = editing.objectModel.objectNBT,original = try Data(contentsOf: fixture.file)
        let worker = WorkPool(name: "Held embedded item copy",count: 1),slot = InventorySlotSession(worker: worker)
        slot.choose(0,entries: [0:stack])
        let gate = DispatchSemaphore(value: 0),started = expectation(description: "Item copy worker held")
        defer { gate.signal() }
        let holding = Task { try await worker.run { started.fulfill(); gate.wait(); return true } }
        await fulfillment(of: [started],timeout: 5)
        slot.copyItem(source: source,key: "Items",path: [],dataVersion: 3955,baseline: data.itemCopyBaseline,
            current: { editing.objectModel.objectNBT },accept: data.copyItem)
        for _ in 0..<1000 where worker.outstanding < 2 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertGreaterThan(worker.outstanding,1)
        session.openDataEditor(tab: .inventory)
        let current = try XCTUnwrap(session.activeDataContext)
        XCTAssertNotEqual(current.id,context.id)
        gate.signal(); _ = try await holding.value; await slot.waitUntilIdle(); await editing.waitForAction()
        XCTAssertNil(session.individual.draft)
        XCTAssertTrue(slot.message.contains("no longer active"),slot.message)
        XCTAssertEqual(session.activeDataContext?.id,current.id)
        XCTAssertEqual(editing.objectModel.objectNBT,source)
        XCTAssertEqual(try Data(contentsOf: fixture.file),original)
        await session.shutdown()
    }
}
