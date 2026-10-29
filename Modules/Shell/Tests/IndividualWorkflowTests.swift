import TestSupport
import Voxel
import Meshing
import MapsCore
import WorldModel
import Formats
import Assets
import Document
import WorldFiles
@testable import WorldModel
import AppKit
import XCTest
@testable import Shell

@MainActor final class IndividualWorkflowTests: XCTestCase {
    func testSelectionIsolationUsesIndependentLocalUndoWithoutChoosingASaveLocation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,parent = try XCTUnwrap(session.editing)
        let selection = BlockSelection(.init(x: 4,y: 0,z: 4),.init(x: 6,y: 2,z: 6))
        parent.select(selection); await parent.waitForSelection()
        let original = try await parent.document.readSelection(SelectionRequest(selection: selection))
        let disk = try Data(contentsOf: fixture.file),revision = parent.documentRevision,history = await parent.document.history(),camera = session.cameraPresentation
        session.openTools(.structure)
        session.workshop.editSelected()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),editing = try XCTUnwrap(child.editing,child.details)
        XCTAssertFalse(editing === parent)
        XCTAssertFalse(editing.document === parent.document)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertTrue(editing.isNewStructure)
        let bounds = BlockSelection(.zero,.init(x: 2,y: 2,z: 2)),point = BlockPosition.zero
        XCTAssertEqual(editing.documentBounds,bounds)
        let placeholder = try XCTUnwrap(editing.structure).file
        XCTAssertFalse(FileManager.default.fileExists(atPath: placeholder.path))
        child.chooseIsolateTool(.select)
        editing.choose(point,extending: false); await editing.waitForSelection()
        XCTAssertEqual(editing.selection,BlockSelection(point,point))
        editing.perform { document,id in
            try await document.fill(BlockSelection(point,point),with: .init(name: "minecraft:glass",properties: [:]),id: id)
        }
        await editing.waitForAction()
        let changedColumn = try await editing.document.column(point.column)
        XCTAssertEqual(changedColumn?.sections[0]?.state(point.x,point.y,point.z).name,"minecraft:glass")
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        editing.undo(); await editing.waitForAction()
        let copy = try await editing.document.readSelection(SelectionRequest(selection: bounds))
        XCTAssertEqual(copy.value.indices.map { copy.value.palette[Int($0)] },original.value.indices.map { original.value.palette[Int($0)] })
        XCTAssertEqual(copy.value.objects,original.value.objects)
        XCTAssertEqual(copy.value.entities,original.value.entities)
        let unchanged = try await parent.document.readSelection(SelectionRequest(selection: selection))
        XCTAssertEqual(unchanged.value.indices.map { unchanged.value.palette[Int($0)] },original.value.indices.map { original.value.palette[Int($0)] })
        XCTAssertEqual(unchanged.value.objects,original.value.objects)
        XCTAssertEqual(unchanged.value.entities,original.value.entities)
        XCTAssertEqual(parent.documentRevision,revision)
        XCTAssertEqual(parent.statusModel.history,history)
        XCTAssertFalse(parent.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file),disk)
        XCTAssertFalse(FileManager.default.fileExists(atPath: placeholder.path))
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertEqual(session.cameraPresentation,camera)
        await session.shutdown()
    }
    func testLateEditCopyKeepsNewerSourceNBTInsteadOfCreatingAnOldTemplate() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),individual = session.individual
        editing.choose(BlockPosition(x: 5,y: 1,z: 5),extending: false)
        session.openIndividual(); await individual.waitUntilIdle(); await editing.settleCurrentAction()
        let context = try XCTUnwrap(individual.context),original = editing.objectModel.objectNBT
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Edit a copy held")
        let holding = Task { try await editing.files.run { started.fulfill(); gate.wait(); return true } }
        await fulfillment(of: [started],timeout: 5)
        individual.editCopy(in: session)
        let updated = try SNBT.encode(InventoryEditing.update(SNBT.decode(original),slot: 0,item: "minecraft:diamond",count: 7,dataVersion: 3955))
        editing.objectModel.objectNBT = updated
        gate.signal(); _ = try await holding.value; await individual.waitUntilIdle()
        XCTAssertNil(individual.draft); XCTAssertEqual(individual.context?.id,context.id)
        XCTAssertEqual(editing.objectModel.objectNBT,updated)
        XCTAssertTrue(individual.message.contains("Edit a copy again"))
        individual.editCopy(in: session); await individual.waitUntilIdle()
        XCTAssertEqual(try SNBT.decode(XCTUnwrap(individual.draft).value.text),try SNBT.decode(updated))
        await session.shutdown()
    }

    func testTemplatePlacesDirectlyIntoWorldAndStructureWithSeparateUndo() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data":.compound(["DataVersion":.int(3955),"LevelName":.string("Placement world")])])
        try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",world.appendingPathComponent("drafts").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        session.open(world,preparedMaterials: materials); await session.waitForOpening()
        let parent = try XCTUnwrap(session.editing,session.details),individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        individual.setCount(3,in: session); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        XCTAssertFalse(individual.canPlace(in: session,target: .structure))
        session.workshop.createEmpty(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.editor),editing = try XCTUnwrap(child.editing,child.details)
        child.openIndividual(useSelection: false); await individual.waitUntilIdle()
        XCTAssertTrue(individual.canPlace(in: child,target: .world))
        individual.place(in: child,target: .world); await individual.waitUntilIdle()
        XCTAssertFalse(session.workshop.active); XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(editing.preview); XCTAssertNotNil(parent.preview)
        XCTAssertEqual(session.paletteTab,.items); XCTAssertFalse(session.canBrushScene)
        XCTAssertFalse(individual.canPlace(in: child,target: .world))
        XCTAssertTrue(parent.moveEntityPreview(to: SIMD3(4.25,2,4.5)))
        parent.apply(); await parent.waitForAction()
        XCTAssertEqual(session.paletteTab,.items); XCTAssertFalse(session.canBrushScene)
        let placed = try await parent.document.column(.init(x: 0,z: 0))
        XCTAssertEqual(placed?.entities.last?.data["Item"]?["count"],.int(3))
        parent.undo(); await parent.waitForAction()
        let parentState = await parent.document.status()
        XCTAssertFalse(parentState.isDirty)
        session.openIndividual(useSelection: false); await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft)
        individual.place(in: session,target: .structure); await individual.waitUntilIdle()
        XCTAssertTrue(session.workshop.active); XCTAssertNil(child.toolWorkspace)
        XCTAssertNil(parent.preview); XCTAssertNotNil(editing.preview)
        XCTAssertEqual(child.paletteTab,.items); XCTAssertFalse(child.canBrushScene)
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(8.25,1,8.5)))
        editing.apply(); await editing.waitForAction()
        XCTAssertEqual(child.paletteTab,.items); XCTAssertFalse(child.canBrushScene)
        let structure = try await editing.document.column(.init(x: 0,z: 0))
        XCTAssertEqual(structure?.entities.first?.data["Item"]?["count"],.int(3))
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        editing.undo(); await editing.waitForAction()
        let structureState = await editing.document.status()
        XCTAssertFalse(structureState.isDirty)
        await session.shutdown()
    }

    func testFailedCatalogAndPlayerChoicesKeepTheCurrentSourceAndDraftTogether() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),individual = session.individual
        editing.choose(BlockPosition(x: 5,y: 1,z: 5),extending: false)
        session.openIndividual(); await individual.waitUntilIdle()
        let context = try XCTUnwrap(individual.context),source = individual.source,identifier = individual.identifier
        individual.choose("minecraft:player",kind: .player,in: session); await individual.waitUntilIdle()
        XCTAssertEqual(individual.context?.id,context.id); XCTAssertEqual(individual.source,source)
        XCTAssertEqual(individual.identifier,identifier); XCTAssertEqual(individual.kind,.block)
        XCTAssertTrue(individual.isLive(in: session)); XCTAssertFalse(individual.message.isEmpty)
        individual.choose("minecraft:player",kind: .entity,in: session); await individual.waitUntilIdle()
        XCTAssertEqual(individual.context?.id,context.id); XCTAssertEqual(individual.source,source)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        individual.setCount(9,in: session); await individual.waitUntilIdle()
        let text = draft.value.text
        individual.choose("minecraft:stone[bad=value]",kind: .item,in: session); await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft); XCTAssertEqual(individual.identifier,"minecraft:diamond")
        XCTAssertEqual(individual.kind,.item); XCTAssertEqual(individual.source,"Catalog")
        XCTAssertEqual(draft.value.text,text)
        individual.selectPlayer("missing-profile",in: session); await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft); XCTAssertNil(individual.context)
        XCTAssertEqual(individual.kind,.item); XCTAssertEqual(individual.identifier,"minecraft:diamond")
        XCTAssertTrue(individual.message.contains("discard"))
        await session.shutdown()
    }

    func testLateTemplatePreviewMutationAndPlacementPreserveNewerEdits() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        XCTAssertTrue(draft.previewIsCurrent)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        for action in 0..<3 {
            let before = draft.value,issueCount = session.issues.issues.count
            if action == 0 { draft.value.text = "{not-valid" }
            let started = expectation(description: "Individual worker held \(action)")
            let holding = Task { try await editing.files.run { started.fulfill(); gate.wait(); return true } }
            await fulfillment(of: [started],timeout: 5)
            switch action {
            case 0: individual.refresh(in: session)
            case 1: individual.setCount(7,in: session)
            default: individual.place(in: session)
            }
            XCTAssertTrue(individual.busy)
            draft.value = try before.settingCount(11+action)
            XCTAssertFalse(draft.previewIsCurrent)
            XCTAssertTrue(draft.previewStatus.contains("needs updating"))
            gate.signal(); _ = try await holding.value; await individual.waitUntilIdle()
            XCTAssertEqual(try SNBT.decode(draft.value.text)["Item"]?["count"],.int(Int32(11+action)))
            XCTAssertFalse(draft.previewIsCurrent); XCTAssertNil(editing.preview)
            XCTAssertEqual(session.toolWorkspace,.individual)
            XCTAssertEqual(session.issues.issues.count,issueCount)
            individual.refresh(in: session); await individual.waitUntilIdle()
            XCTAssertTrue(draft.previewIsCurrent)
        }
        individual.discardTemplate(in: session)
        let started = expectation(description: "Catalog category changed while preparing")
        let holding = Task { try await editing.files.run { started.fulfill(); gate.wait(); return true } }
        await fulfillment(of: [started],timeout: 5)
        individual.choose("minecraft:sheep",kind: .entity,in: session)
        individual.catalogKind = .block
        gate.signal(); _ = try await holding.value; await individual.waitUntilIdle()
        XCTAssertEqual(individual.kind,.entity); XCTAssertEqual(individual.identifier,"minecraft:sheep")
        XCTAssertEqual(individual.catalogKind,.block)
        await session.shutdown()
    }

    func testDiscardedTemplateCannotReplaceTheCurrentObjectThroughAnOldReference() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:stone",kind: .block,in: session); await individual.waitUntilIdle()
        let previous = try XCTUnwrap(individual.draft)
        individual.discardTemplate(in: session)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        let current = try XCTUnwrap(individual.draft)
        individual.resume(previous,in: session); await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === current)
        XCTAssertEqual(individual.identifier,"minecraft:diamond")
        await session.shutdown()
    }

    func testCatalogWithoutSelectionKeepsDraftsAndPlacesOneCopyWithUndo() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),individual = session.individual
        editing.clear(); session.openIndividual()
        XCTAssertEqual(session.toolWorkspace,.individual); XCTAssertNil(individual.context)
        individual.choose("minecraft:sheep",kind: .entity,in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft,individual.message)
        guard case .compound(var root) = try SNBT.decode(draft.value.text) else { return XCTFail("Sheep template") }
        root["Color"] = .byte(14)
        draft.value.text = try SNBT.encode(.compound(root))
        individual.choose("minecraft:stone",kind: .block,in: session); await individual.waitUntilIdle()
        individual.choose("minecraft:sheep",kind: .entity,in: session); await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft)
        XCTAssertEqual(try SNBT.decode(draft.value.text)["Color"],.byte(14))
        editing.materialModel.filterExpression = "minecraft:diamond_block"
        XCTAssertTrue(editing.placement.setContents(creatures: false)); editing.pasteOptions.copies = 4
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertNil(session.toolWorkspace); XCTAssertTrue(editing.placement.followsCursor)
        XCTAssertFalse(session.input.prefersLook)
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(plan.repeatCount,1); XCTAssertTrue(plan.creatures); XCTAssertFalse(plan.blocks)
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(10.25,1,3.5)))
        editing.apply(); await editing.waitForAction()
        let placed = try await editing.document.column(.init(x: 0,z: 0))
        let sheep = try XCTUnwrap(placed?.entities.first { $0.id == "minecraft:sheep" })
        XCTAssertEqual(sheep.position,SIMD3(10.25,1,3.5)); XCTAssertEqual(sheep.data["Color"],.byte(14))
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        editing.undo(); await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0,z: 0))
        XCTAssertEqual(undone?.entities.count,2)
        await session.shutdown()
    }

    func testSelectedChestUsesTheExistingDraftAndItsCopyPreservesUnappliedInventory() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),individual = session.individual
        let point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); session.openIndividual()
        await individual.waitUntilIdle(); await editing.settleCurrentAction()
        XCTAssertEqual(individual.context?.target,.block)
        XCTAssertTrue(individual.source.hasPrefix("Structure · source.nbt"))
        XCTAssertEqual(individual.identifier,"minecraft:chest")
        individual.catalogKind = .item
        XCTAssertEqual(individual.kind,.block)
        let original = try SNBT.decode(editing.objectModel.objectNBT)
        let changed = try InventoryEditing.update(original,slot: 0,item: "minecraft:diamond",count: 1,dataVersion: 3955)
        editing.objectModel.objectNBT = try SNBT.encode(changed)
        session.closeTools(); session.openIndividual()
        await individual.waitUntilIdle(); await editing.settleCurrentAction()
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT),changed)
        individual.editCopy(in: session); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft,individual.message)
        let copy = try draft.value.clipboard()
        XCTAssertTrue(draft.source.hasPrefix("Copy · Structure"))
        XCTAssertEqual(copy.objects.first?.data["CustomChest"],.long(99))
        XCTAssertEqual(copy.objects.first?.data["Items"]?.items.first?["count"],.int(1))
        let column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.blockEntities.first?.data["Items"]?.items.count,0)
        XCTAssertTrue(editing.objectModel.drafts.isDirty)
        await session.shutdown()
    }

    func testLiveEntityNBTStillAppliesAndUndoesThroughIndividual() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,[fixture.value.entities![0]])).first)
        editing.select(entity); session.openIndividual(); await editing.settleCurrentAction()
        XCTAssertEqual(session.individual.context?.target,.entities)
        let root = try SNBT.decode(editing.objectModel.entitiesNBT)
        editing.objectModel.entitiesNBT = try SNBT.encode(NBTPath(components: [.key("Entities"),.index(0),.key("CustomCow")]).replacing(in: root,with: .long(73)))
        editing.proposeEntities(); await editing.settleCurrentAction()
        editing.apply(); await editing.waitForAction()
        let after = try await editing.document.column(.init(x: 0,z: 0))
        XCTAssertEqual(after?.entities.first?.data["CustomCow"],.long(73))
        editing.undo(); await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0,z: 0))
        XCTAssertEqual(undone?.entities.first?.data["CustomCow"],.long(42))
        await session.shutdown()
    }

    func testIndividualMovesBetweenParentAndWorkshopWithoutLosingTheTemplate() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,individual = session.individual,parent = try XCTUnwrap(session.editing)
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        individual.setCount(7,in: session); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        try await session.workshop.create(fixture.value,to: fixture.root.appendingPathComponent("child.nbt"))
        let child = try XCTUnwrap(session.workshop.editor)
        await child.waitForOpening()
        XCTAssertTrue(child.individual === individual)
        child.openIndividual(useSelection: false); await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft)
        let editing = try XCTUnwrap(child.editing)
        individual.place(in: child); await individual.waitUntilIdle()
        XCTAssertNotNil(editing.preview); XCTAssertNil(parent.preview)
        XCTAssertEqual(editing.preview?.placement?.clipboard.entities?.first?["Item"]?["count"],.int(7))
        editing.cancel(); session.workshop.returnToDocument()
        session.openStructure()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertTrue(individual.draft === draft)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(child.toolWorkspace)
        await session.shutdown()
    }

    func testWorldIndividualEntersANewStructureWithoutAFileDialogAndReturnsWithACopy() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data":.compound(["DataVersion":.int(3955),"LevelName":.string("Individual world")])])
        try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: world.appendingPathComponent("level.dat"))
        var dialogs = 0
        let session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",world.appendingPathComponent("drafts").path]),dialogs: WindowDialogs { _,complete in dialogs += 1; complete(.cancel) })
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        session.open(world,preparedMaterials: materials); await session.waitForOpening()
        let parent = try XCTUnwrap(session.editing,session.details),individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        individual.setCount(3,in: session); await individual.waitUntilIdle()
        session.openStructure(); XCTAssertEqual(session.toolWorkspace,.structures)
        session.workshop.createEmpty(); await session.workshop.waitUntilReady()
        XCTAssertEqual(dialogs,0)
        let child = try XCTUnwrap(session.workshop.editor),editing = try XCTUnwrap(child.editing,child.details)
        child.openIndividual(useSelection: false); await individual.waitUntilIdle()
        individual.place(in: child); await individual.waitUntilIdle()
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(8.25,1,8.5)))
        editing.apply(); await editing.waitForAction()
        let placed = try await editing.document.column(.init(x: 0,z: 0))
        XCTAssertEqual(placed?.entities.first?.data["Item"]?["count"],.int(3))
        let parentState = await parent.document.status()
        XCTAssertFalse(parentState.isDirty)
        session.workshop.returnToDocument(); session.openStructure()
        XCTAssertTrue(session.workshop.active)
        await session.shutdown()
    }

    func testLateTemplateCannotReplaceAnotherWorkspaceOrReopenedDocument() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:cow",kind: .entity,in: session)
        let request = Task { await individual.waitUntilIdle() }
        session.openMap(.north)
        await request.value
        XCTAssertNil(individual.draft); XCTAssertTrue(session.maps.shown)
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        individual.place(in: session); session.openMap(.north); await individual.waitUntilIdle()
        XCTAssertNil(session.editing?.preview)
        XCTAssertTrue(session.maps.shown)
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:sheep",kind: .entity,in: session)
        await fixture.open(); await individual.waitUntilIdle()
        XCTAssertEqual(individual.draft?.identifier,"minecraft:diamond"); XCTAssertNil(session.toolWorkspace)
        await session.shutdown()
    }

    func testCatalogWithoutSelectionAndNewStructureUseTheWorldItemFormat() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let metadata: NBT = .compound(["Data":.compound(["DataVersion":.int(3700),"LevelName":.string("Legacy items")])])
        try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: scenario.world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",scenario.world.appendingPathComponent("drafts").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        session.open(scenario.world,preparedMaterials: materials); await session.waitForOpening()
        XCTAssertNotNil(session.editing,session.details)
        session.openIndividual(useSelection: false)
        session.individual.choose("minecraft:diamond",kind: .item,in: session); await session.individual.waitUntilIdle()
        let value = try XCTUnwrap(session.individual.draft).value
        XCTAssertEqual(value.dataVersion,3700)
        XCTAssertEqual(try SNBT.decode(value.text)["Item"]?["Count"],.byte(1))
        session.openStructure(); session.workshop.createEmpty(); await session.workshop.waitUntilReady()
        XCTAssertEqual(session.workshop.editor?.editing?.structure?.clipboard.dataVersion,3700)
        session.workshop.returnToDocument()
        let newer: NBT = .compound(["Data":.compound(["DataVersion":.int(3955),"LevelName":.string("Modern items")])])
        try Deflater.encode(NBTWriter.encode(newer),gzip: true).write(to: scenario.world.appendingPathComponent("level.dat"))
        session.open(scenario.world,preparedMaterials: materials); await session.waitForOpening()
        session.openIndividual(useSelection: false)
        session.individual.choose("minecraft:diamond",kind: .item,in: session); await session.individual.waitUntilIdle()
        XCTAssertEqual(session.individual.draft?.value.dataVersion,3955)
        XCTAssertEqual(try SNBT.decode(try XCTUnwrap(session.individual.draft).value.text)["Item"]?["count"],.int(1))
        await session.shutdown()
    }

    func testSavedPlayerUsesItsOwnInventoryDraftAndSaveWithoutBecomingAPlaceableEntity() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",scenario.world.appendingPathComponent("drafts").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        session.open(scenario.world,preparedMaterials: materials); await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing,session.details),individual = session.individual
        session.openIndividual(useSelection: false)
        individual.selectPlayer(scenario.player.id,in: session); await individual.waitUntilIdle()
        XCTAssertEqual(individual.context?.target,.player); XCTAssertEqual(individual.context?.playerID,scenario.player.id)
        XCTAssertTrue(individual.source.hasPrefix("World ·")); XCTAssertNil(individual.draft)
        let contextID = individual.context?.id
        XCTAssertTrue(individual.playerPreviewStatus(in: session).contains("up to date"))
        session.players.text = try SNBT.encode(scenario.updated)
        XCTAssertTrue(individual.playerPreviewStatus(in: session).contains("needs updating"))
        individual.refreshPlayer(in: session); await individual.waitUntilIdle()
        XCTAssertEqual(individual.context?.id,contextID)
        XCTAssertTrue(individual.playerPreviewStatus(in: session).contains("up to date"))
        XCTAssertEqual(try Data(contentsOf: scenario.file),scenario.original)
        session.closeTools(); session.openIndividual(useSelection: false)
        individual.selectPlayer(scenario.player.id,in: session); await individual.waitUntilIdle()
        XCTAssertEqual(try SNBT.decode(session.players.text),scenario.updated)
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertNil(editing.preview)
        await session.savePlayerData()
        XCTAssertFalse(session.players.hasUnsavedChanges,session.players.status)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player,scenario.updated)
        let context = try XCTUnwrap(individual.context)
        let data = DataWorkspace(session: session,editing: editing,players: session.players,context: context)
        let original = session.players.text
        await session.players.choose(nil)
        XCTAssertEqual(data.text.wrappedValue,original)
        data.text.wrappedValue = "{WrongProfile:1b}"
        XCTAssertEqual(session.players.draftText(for: scenario.player.id),original)
        await session.shutdown()
    }

    func testKeyboardIndividualAndStructureDoNotCaptureTextOrKeyRepeats() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,viewport = MetalViewport(session: session)
        func key(_ code: UInt16,repeatEvent: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,location: .zero,modifierFlags: [],timestamp: 1,windowNumber: 0,context: nil,characters: "",charactersIgnoringModifiers: "",isARepeat: repeatEvent,keyCode: code))
        }
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual),editingText: true))
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.structure),editingText: true))
        XCTAssertNil(session.toolWorkspace)
        let selection = session.editing?.selection
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual)))
        XCTAssertEqual(session.toolWorkspace,.individual)
        XCTAssertEqual(session.editing?.selection,selection)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual,repeatEvent: true)))
        XCTAssertEqual(session.toolWorkspace,.individual)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.structure)))
        XCTAssertNil(session.toolWorkspace)
        await session.shutdown()
    }

    func testItemComponentsCountTypePassengersAndCopyIdentityArePreserved() throws {
        let components: NBT = .compound(["minecraft:custom_data":.compound(["Number":.long(101),"Empty":.list(type: 8,[])])])
        for version in [3700,3955] {
            var template = try IndividualTemplate.create(kind: .item,identifier: "minecraft:diamond",dataVersion: version)
            guard case .compound(var root) = try SNBT.decode(template.text),case .compound(var stack)? = root["Item"] else { return XCTFail("Item template") }
            stack["components"] = components; root["Item"] = .compound(stack)
            template = try IndividualTemplate.copy(BlockClipboard(dataVersion: version,size: SIMD3(1,1,1),palette: [.air],indices: [BlockClipboard.omitted],objects: [],entities: [.compound(root)]),kind: .item)
            template = try template.settingCount(7)
            let clipboard = try template.clipboard()
            let stored = try XCTUnwrap(clipboard.entities?.first?["Item"])
            XCTAssertEqual(stored[version >= 3837 ? "count" : "Count"],version >= 3837 ? .int(7) : .byte(7))
            XCTAssertEqual(stored["components"],components)
            let entities = try EntityTree.translated(clipboard.entities ?? [],by: SIMD3(4.25,2,6.5),copy: true)
            XCTAssertNotEqual(entities.first?["UUID"],clipboard.entities?.first?["UUID"])
            XCTAssertEqual(entities.first?["Item"],stored)
        }
        XCTAssertThrowsError(try IndividualTemplate.create(kind: .player,identifier: "minecraft:player",dataVersion: 3955))
        let player = IndividualTemplate(kind: .entity,state: .air,text: "{id:\"minecraft:player\",Pos:[0d,0d,0d]}",dataVersion: 3955)
        XCTAssertThrowsError(try player.clipboard())
    }

    func testPreviewBlockStatePreservesTypedBlockDataAndUndo() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); await editing.selectionModel.information.wait()
        let old = try XCTUnwrap(editing.selectionModel.selectionState)
        let new = try BlockCatalog.resolve("minecraft:chest[facing=east]")
        editing.previewIndividualState(new,expected: old,at: point); await editing.waitForAction()
        XCTAssertNotNil(editing.preview,editing.statusModel.message)
        editing.apply(); await editing.waitForAction()
        let changed = try await editing.document.readSelection(BlockSelection(point,point))
        XCTAssertEqual(changed.state(.zero),new); XCTAssertEqual(changed.objects.first?.data["CustomChest"],.long(99))
        editing.undo(); await editing.waitForAction()
        let undone = try await editing.document.readSelection(BlockSelection(point,point))
        XCTAssertEqual(undone.state(.zero),old); XCTAssertEqual(undone.objects.first?.data["CustomChest"],.long(99))
        await fixture.session.shutdown()
    }
}
