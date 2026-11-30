import AppKit
import Assets
import DataEditing
import Document
import Editing
import Formats
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionInformationAndDataTests: XCTestCase {
    func testHorseInfoUsesStoredHealthAttributesAgeOwnerAndEquipmentWithoutSpeciesDefaults() throws {
        let root = try SNBT.decode(
            "{Entities:[{id:'minecraft:horse',UUID:[I;0,0,0,1],Pos:[2.5d,7d,3d],Health:7f,Age:-40,Owner:[I;0,0,0,2],Tags:['ranch'],Attributes:[{Name:'minecraft:generic.max_health',Base:28d}],ArmorItems:[{},{},{},{id:'minecraft:iron_helmet',Count:1b}],Foreign:99L}]}"
        )
        let info = try SelectionInstanceInformation.read(root, entities: true, dataVersion: 3955)
        XCTAssertEqual(info.resource, .init(resourceID: "minecraft:horse", kind: .entity))
        XCTAssertEqual(info.facts.first { $0.title == "Health" }?.text, "7 HP")
        XCTAssertEqual(info.facts.first { $0.title == "Effective maximum health" }?.text, "28 HP")
        XCTAssertTrue(info.facts.contains { $0.title == "Age" && $0.text.contains("-40") })
        XCTAssertTrue(info.facts.contains { $0.title == "Owner" && $0.text.hasSuffix("000000000002") })
        XCTAssertTrue(info.facts.contains { $0.title == "Armor" && $0.text.contains("Iron Helmet") })
        XCTAssertTrue(info.facts.contains { $0.title == "Tags" && $0.text.contains("ranch") })
        XCTAssertFalse(info.facts.contains { ["Food", "Possible drops", "Obtaining", "Recipe"].contains($0.title) })
        let empty = try SelectionInstanceInformation.read(SNBT.decode("{Entities:[{id:'minecraft:horse',Pos:[0d,0d,0d]}]}"), entities: true, dataVersion: 3955)
        XCTAssertFalse(
            empty.facts.contains { $0.title == "Health" || $0.title == "Effective maximum health" || $0.title == "Age" || $0.title == "Cannot take damage" })
    }

    func testBlockItemPlayerAndUnknownFactsStayOnTheirTypedResourceAndActualStoredValues() throws {
        let state = try BlockState(identifier: "minecraft:chest[facing=east]")
        let block = try SelectionInstanceInformation.read(
            SNBT.decode("{id:'minecraft:chest',Items:[],Lock:'key'}"), entities: false, state: state, dataVersion: 3955)
        XCTAssertEqual(block.resource, .init(resourceID: "minecraft:chest", kind: .block))
        XCTAssertTrue(block.facts.contains { $0.title == "facing" && $0.text == "east" })
        XCTAssertTrue(block.facts.contains { $0.title == "Items entries" && $0.text == "0" })
        let item = try SelectionInstanceInformation.read(
            SNBT.decode("{Entities:[{id:'minecraft:item',Pos:[1d,2d,3d],Item:{id:'minecraft:apple',count:3},Age:40s}]}"), entities: true, dataVersion: 3955)
        XCTAssertEqual(item.resource, .init(resourceID: "minecraft:apple", kind: .item))
        XCTAssertEqual(item.facts.first { $0.title == "Quantity" }?.text, "3")
        XCTAssertFalse(item.facts.contains { $0.title == "Food" })
        let player = try SelectionInstanceInformation.read(
            SNBT.decode("{Health:6f,Inventory:[],foodLevel:7,Foreign:99L}"), entities: false, player: true, dataVersion: 3955)
        XCTAssertEqual(player.resource, .init(resourceID: "minecraft:player", kind: .entity))
        XCTAssertEqual(player.facts.first { $0.title == "Health" }?.text, "6 HP")
        XCTAssertFalse(player.facts.contains { $0.title == "Dimension" || $0.title == "Effective maximum health" })
        let unknown = try SelectionInstanceInformation.read(
            SNBT.decode("{Entities:[{id:'example:machine',Pos:[1d,2d,3d],Tags:['custom']}]}"), entities: true, dataVersion: 3955)
        XCTAssertEqual(unknown.resource, .init(resourceID: "example:machine", kind: .entity))
        XCTAssertFalse(unknown.facts.contains { $0.title == "Health" })
    }

    func testGroupInformationDoesNotPretendThatTheFirstRootRepresentsTheSet() throws {
        let root = try SNBT.decode(
            "{Entities:[{id:'minecraft:horse',Pos:[0d,0d,0d],Health:7f,Silent:1b},{id:'minecraft:cow',Pos:[1d,0d,0d],Health:12f,Silent:0b}]}")
        let info = try SelectionInstanceInformation.read(root, entities: true, dataVersion: 3955)
        XCTAssertNil(info.resource)
        XCTAssertEqual(info.facts.first { $0.title == "Root entities" }?.text, "2")
        XCTAssertEqual(info.facts.first { $0.title == "Health" }?.text, "Mixed")
        XCTAssertEqual(info.facts.first { $0.title == "Silent" }?.text, "Mixed")
    }

    func testExactWikiLinkWorksBeforeTheLibraryLoadsAndKeepsItemAndEntityKinds() {
        let wiki = WikiSession()
        wiki.open(.init(resourceID: "minecraft:apple", kind: .item))
        XCTAssertEqual(wiki.entryID, "minecraft:apple")
        XCTAssertEqual(wiki.entryKind, "item")
        wiki.open(.init(resourceID: "minecraft:player", kind: .entity))
        XCTAssertEqual(wiki.entryID, "minecraft:player")
        XCTAssertEqual(wiki.entryKind, "entity")
        XCTAssertTrue(wiki.goBack())
        XCTAssertEqual(wiki.entryKind, "item")
    }

    func testFirstNativeNamePressOpensInfoWithoutReselectingAndAnOldNameCannotOpenAnotherInstance() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:horse")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let roots = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        editing.select(roots[0])
        await editing.waitForSelection()
        let target = SelectionInspectorTarget(editing: editing, player: nil)
        let camera = session.cameraPresentation
        let version = editing.selectionModel.targetVersion
        let history = editing.statusModel.history
        let host = host(
            WorkspaceSelectionOverlay(session: session, editing: editing, projections: editing.projections, modelSize: CGSize(width: 240, height: 180)),
            size: CGSize(width: 240, height: 180))
        await waitForLayout(host, when: { self.descendants(host).contains { $0 is InstanceIdentityControl } })
        let control = try XCTUnwrap(descendants(host).compactMap { $0 as? InstanceIdentityControl }.first)
        let staleAction = control.activate
        XCTAssertTrue(control.accessibilityPerformPress())
        XCTAssertEqual(session.selectionInspectorPage, .info)
        XCTAssertEqual(editing.selectionModel.targetVersion, version)
        XCTAssertEqual(editing.selectedEntity, roots[0])
        XCTAssertEqual(session.cameraPresentation, camera)
        session.closeSelectionInspector()
        editing.select(roots[1])
        staleAction(false)
        session.activateSelectionInformation(target)
        XCTAssertEqual(session.selectionInspectorPage, .model)
        XCTAssertEqual(editing.selectedEntity, roots[1])
        XCTAssertEqual(editing.statusModel.history, history)
        host.rootView = AnyView(EmptyView())
        await session.shutdown()
    }

    func testSingleRegionAndGroupUseOneDataScopeAcrossAllTabsAndBulkInventoryHasNoEntityPicker() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:horse")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let roots = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        editing.select(roots[0])
        SelectionActions(editing: editing, session: session).command(.properties).perform()
        await editing.waitForDataChange()
        let single = try XCTUnwrap(session.dataEditor)
        XCTAssertFalse(single.bulkEntities)
        XCTAssertEqual(single.request?.entity, roots[0])
        for tab in DataEditorTab.allCases {
            session.updateDataContext(tab: tab)
            XCTAssertEqual(session.dataEditor?.id, single.id)
            XCTAssertEqual(session.dataEditor?.request, single.request)
        }
        session.closeDataEditor()
        editing.select(BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 4, y: 3, z: 4)))
        SelectionActions(editing: editing, session: session).command(.properties).perform()
        await editing.waitForDataChange()
        let region = try XCTUnwrap(session.dataEditor)
        XCTAssertEqual(region.target, .block)
        XCTAssertTrue(region.bulkBlocks)
        XCTAssertNil(region.request?.entity)
        session.changeDataScope(.entities, from: region)
        await editing.waitForDataChange()
        let creatures = try XCTUnwrap(session.dataEditor)
        XCTAssertTrue(creatures.bulkEntities)
        for tab in DataEditorTab.allCases {
            session.updateDataContext(tab: tab)
            XCTAssertEqual(session.dataEditor?.id, creatures.id)
            XCTAssertEqual(session.dataEditor?.target, .entities)
            XCTAssertEqual(session.dataEditor?.request, creatures.request)
        }
        session.closeDataEditor()
        try await editing.selectEntities(roots)
        XCTAssertTrue(WorkspaceSelectionOverlay.hasSelection(in: session, editing: editing))
        XCTAssertEqual(InspectorPage.available(in: session, editing: editing), [.model, .info])
        let layout = WorkspaceSelectionLayout(size: CGSize(width: 1280, height: 800), rightInset: 0, compactGroup: true)
        XCTAssertEqual(layout.model.height, 44)
        SelectionActions(editing: editing, session: session).command(.properties).perform()
        session.updateDataContext(tab: .inventory)
        await editing.waitForDataChange()
        let group = try XCTUnwrap(session.dataEditor)
        XCTAssertTrue(group.bulkEntities)
        XCTAssertEqual(group.request?.group?.entities, roots.map { $0.withVersion(.known(fixture.value.dataVersion)) })
        let host = host(DataWorkspace(session: session, editing: editing, players: session.players, context: group), size: CGSize(width: 320, height: 480))
        await waitForLayout(host)
        XCTAssertTrue(descendants(host).compactMap { $0 as? NSPopUpButton }.isEmpty)
        for tab in DataEditorTab.allCases {
            session.updateDataContext(tab: tab)
            XCTAssertEqual(session.dataEditor?.id, group.id)
            XCTAssertEqual(session.dataEditor?.request, group.request)
        }
        host.rootView = AnyView(EmptyView())
        await session.shutdown()
    }

    func testOldRawBindingAndAcceptanceCannotWriteIntoANewSameNamedEntity() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:horse")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let roots = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        editing.select(roots[0])
        session.openDataEditor(tab: .nbt)
        await editing.waitForDataChange()
        let first = try XCTUnwrap(session.dataEditor)
        let binding = DataWorkspace(session: session, editing: editing, players: session.players, context: first).text
        binding.wrappedValue = try SNBT.encode(try NBTPath("Entities[0].CustomCow").replacing(in: SNBT.decode(binding.wrappedValue), with: .long(84)))
        XCTAssertTrue(binding.wrappedValue.contains("84L"))
        editing.select(roots[1])
        session.openDataEditor(tab: .nbt)
        await editing.waitForDataChange()
        let next = try XCTUnwrap(session.dataEditor)
        let current = DataWorkspace(session: session, editing: editing, players: session.players, context: next).text
        let second = current.wrappedValue
        binding.wrappedValue = "{Entities:[]}"
        session.applyDataEditorChanges(first)
        session.refreshDataPreview(first)
        await session.waitForDataAcceptance()
        await session.waitForDataPreview()
        XCTAssertTrue(binding.wrappedValue.isEmpty)
        XCTAssertEqual(current.wrappedValue, second)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testSharedGroupPreviewAndImmediateEachPreserveForeignDataSaveReopenAndUndoOnce() async throws {
        for immediately in [false, true] {
            let fixture = try EditorFeedbackFixture(entityID: "minecraft:horse")
            defer { fixture.remove() }
            var value = fixture.value
            value.entities = (value.entities ?? []).enumerated().map { index, node in
                guard case .compound(var fields) = node else { return node }
                fields["Silent"] = index == 0 ? .byte(1) : .short(0)
                return .compound(fields)
            }
            try StructureFormat.write(value, to: fixture.file)
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let roots = try WorldEntity.read(.list(type: 10, value.entities ?? []))
            try await editing.selectEntities(roots)
            editing.brushModel.applyImmediately = immediately
            session.openDataEditor()
            await editing.waitForDataChange()
            let context = try XCTUnwrap(session.dataEditor)
            let draft = try XCTUnwrap(context.draft(in: editing))
            await draft.properties.refresh(draft.text, entities: true, dataVersion: 3955, sharedEntities: true)
            let silent = try XCTUnwrap(draft.properties.fields.first { $0.path.last == .key("Silent") })
            XCTAssertTrue(silent.mixed)
            draft.properties.edit("1", property: silent)
            editing.proposeEntities(immediately: immediately)
            await editing.waitForDataChange()
            await editing.waitForAction()
            await editing.previewWork.wait()
            if !immediately {
                XCTAssertNotNil(editing.preview)
                XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
                editing.apply()
                await editing.waitForAction()
            }
            XCTAssertEqual(editing.statusModel.history.entries.count, 1)
            XCTAssertFalse(editing.objectModel.dataInput.isDirty)
            let accepted = try await editing.document.readSelection(value.selection(at: .zero))
            XCTAssertEqual(accepted.entities?.count, 2)
            XCTAssertEqual(accepted.entities?[0]["Silent"], .byte(1))
            XCTAssertEqual(accepted.entities?[1]["Silent"], .short(1))
            XCTAssertEqual(accepted.entities?.map { $0["CustomCow"] }, value.entities?.map { $0["CustomCow"] })
            XCTAssertEqual(accepted.indices.map { accepted.palette[Int($0)] }, value.indices.map { value.palette[Int($0)] })
            XCTAssertEqual(accepted.objects, value.objects)
            editing.save()
            await editing.waitForAcceptedWrites()
            XCTAssertFalse(editing.statusModel.isDirty, editing.statusModel.fileMessage)
            let saved = try StructureFormat.read(fixture.file)
            XCTAssertEqual(saved.entities, accepted.entities)
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.readSelection(value.selection(at: .zero))
            XCTAssertEqual(undone.entities, value.entities)
            XCTAssertEqual(try StructureFormat.read(fixture.file).entities, accepted.entities)
            await session.shutdown()
        }
    }

    func testRegionInfoHasOneMaterialListAndCloseWithoutASecondAnalysisSurface() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let session = scenario.fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        editing.select(try XCTUnwrap(editing.documentBounds))
        session.openSelectionInspector(.info)
        let before = try Data(contentsOf: scenario.fixture.file)
        let size = CGSize(width: 640, height: 740)
        let host = host(WorkspaceSelectionDetails(session: session, editing: editing, viewport: size, origin: .constant(nil)), size: size)
        await waitForLayout(host, when: { editing.currentAnalysis != nil })
        await waitForLayout(host, when: { self.hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Selection materials\n") == true } })
        XCTAssertEqual(hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Selection materials\n") == true }.count, 1)
        XCTAssertEqual(hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Close selection details · Esc\n") == true }.count, 1)
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Detailed analysis\n") == true })
        XCTAssertEqual(editing.currentAnalysis?.composition.blocks, 35)
        XCTAssertEqual(editing.currentAnalysis?.revision, editing.documentRevision)
        XCTAssertFalse(editing.statusModel.fileMessage.contains("Analysis complete"))
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("selection-information-region.png"))
        }
        XCTAssertEqual(try Data(contentsOf: scenario.fixture.file), before)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        host.rootView = AnyView(EmptyView())
        await session.shutdown()
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        descendants(view).compactMap { $0 as? HoverHintTarget }
    }

    private func host(_ content: some View, size: CGSize) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(content.font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()))
        host.frame = CGRect(origin: .zero, size: size)
        return host
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
