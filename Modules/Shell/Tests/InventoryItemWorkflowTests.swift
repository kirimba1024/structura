import DataEditing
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
        let session = fixture.session,editing = try XCTUnwrap(session.editing),individual = session.individual
        let point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); session.openIndividual(); await individual.waitUntilIdle(); await editing.settleCurrentAction()
        let context = try XCTUnwrap(individual.context)
        XCTAssertEqual(session.documentName,namedFile.lastPathComponent)
        XCTAssertEqual(session.title,namedFile.lastPathComponent+" — Structura")
        XCTAssertEqual(individual.source,"Structure · "+namedFile.lastPathComponent)
        let stack = try NBTPath(components: [.key("count")]).replacing(in: stored,with: .int(1))
        let root = try NBTPath(components: [.key("Items")]).replacing(in: SNBT.decode(editing.objectModel.objectNBT),with: .list(type: 10,[stack]))
        editing.objectModel.objectNBT = try SNBT.encode(root)
        let source = editing.objectModel.objectNBT
        let data = DataWorkspace(session: session,editing: editing,players: session.players,context: context,embedded: true)
        let slot = InventorySlotSession(worker: editing.files)
        slot.choose(0,entries: [0:stack])
        slot.copyItem(source: source,key: "Items",path: [],dataVersion: 3955,baseline: data.itemCopyBaseline,current: { editing.objectModel.objectNBT },accept: data.copyItem)
        await slot.waitUntilIdle(); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft,slot.message)
        XCTAssertTrue(draft.source.contains(namedFile.lastPathComponent)); XCTAssertTrue(draft.source.hasSuffix("Items[0]"))
        XCTAssertTrue(draft.source.contains("5, 1, 5"))
        XCTAssertEqual(editing.objectModel.objectNBT,source); XCTAssertTrue(editing.objectModel.drafts.isDirty)
        XCTAssertNil(individual.context)
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(9.25,1,4.5)))
        editing.apply(); await editing.waitForAction()
        let after = try await editing.document.column(point.column)
        let item = try XCTUnwrap(after?.entities.first { $0.id == "minecraft:item" })
        XCTAssertEqual(item.position,SIMD3(9.25,1,4.5)); XCTAssertEqual(item.data["Item"]?["components"],stack["components"])
        XCTAssertNil(item.data["Item"]?["Slot"])
        XCTAssertEqual(after?.blockEntities.first?.data["Items"]?.items,[stored])
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        editing.undo(); await editing.waitForAction()
        let undone = try await editing.document.column(point.column)
        XCTAssertFalse(undone?.entities.contains { $0.id == "minecraft:item" } == true)
        XCTAssertEqual(editing.objectModel.drafts.current(.block(point))?.text,source)
        XCTAssertEqual(try Data(contentsOf: fixture.file),originalFile)
        XCTAssertEqual(try Data(contentsOf: namedFile),originalFile)
        await session.shutdown()
    }

    func testPlayerEnderItemCopyOpensIndividualWithoutSavingTheProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",scenario.world.appendingPathComponent("drafts").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        session.open(scenario.world,preparedMaterials: materials); await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing,session.details)
        await session.players.loadIfNeeded(); await session.players.choose(scenario.player.id)
        session.openPlayerDataEditor(tab: .inventory,inventoryKey: "EnderItems")
        let context = try XCTUnwrap(session.dataEditor)
        let data = DataWorkspace(session: session,editing: editing,players: session.players,context: context)
        let text = session.players.text,stack = try XCTUnwrap(SNBT.decode(text)["EnderItems"]?.items.first)
        let slot = InventorySlotSession(worker: session.players.worker)
        slot.choose(4,entries: [4:stack])
        slot.copyItem(source: text,key: "EnderItems",path: [],dataVersion: 3955,baseline: data.itemCopyBaseline,current: { session.players.text },accept: data.copyItem)
        await slot.waitUntilIdle(); await session.individual.waitUntilIdle()
        let draft = try XCTUnwrap(session.individual.draft,slot.message)
        XCTAssertEqual(session.toolWorkspace,.individual); XCTAssertNil(session.dataEditor)
        XCTAssertEqual(try draft.value.clipboard().entities?.first?["Item"]?["count"],.int(11))
        XCTAssertTrue(draft.source.contains(scenario.file.lastPathComponent)); XCTAssertTrue(draft.source.hasSuffix("EnderItems[0]"))
        XCTAssertEqual(session.players.text,text); XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file),scenario.original)
        XCTAssertTrue(session.individual.canPlace(in: session))
        await session.shutdown()
    }
}
