import AppKit
import Assets
import Document
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import Workshop
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class IndividualWorkflowTests: XCTestCase {
    func testSelectionIsolationUsesIndependentLocalUndoWithoutChoosingASaveLocation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let parent = try XCTUnwrap(session.editing)
        let selection = BlockSelection(.init(x: 4, y: 0, z: 4), .init(x: 6, y: 2, z: 6))
        parent.select(selection)
        await parent.waitForSelection()
        let original = try await parent.document.readSelection(SelectionRequest(selection: selection))
        let disk = try Data(contentsOf: fixture.file)
        let revision = parent.documentRevision
        let history = await parent.document.history()
        let visibleHistory = parent.statusModel.history
        let camera = session.cameraPresentation
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing, child.details)
        XCTAssertFalse(editing === parent)
        XCTAssertFalse(editing.document === parent.document)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertTrue(editing.isNewStructure)
        let bounds = BlockSelection(.zero, .init(x: 2, y: 2, z: 2))
        let point = BlockPosition.zero
        let size = IsolateSpace.minimumSize
        XCTAssertEqual(editing.documentBounds, BlockSelection(.zero, .init(x: size.x - 1, y: size.y - 1, z: size.z - 1)))
        let placeholder = try XCTUnwrap(editing.structure).file
        XCTAssertFalse(FileManager.default.fileExists(atPath: placeholder.path))
        child.chooseIsolateTool(.select)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
        let changedColumn = try await editing.document.column(point.column)
        XCTAssertEqual(changedColumn?.sections[0]?.state(point.x, point.y, point.z).name, "minecraft:glass")
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let copy = try await editing.document.readSelection(SelectionRequest(selection: bounds))
        XCTAssertEqual(copy.value.indices.map { copy.value.palette[Int($0)] }, original.value.indices.map { original.value.palette[Int($0)] })
        XCTAssertEqual(copy.value.objects, original.value.objects)
        XCTAssertEqual(copy.value.entities, original.value.entities)
        let unchanged = try await parent.document.readSelection(SelectionRequest(selection: selection))
        XCTAssertEqual(unchanged.value.indices.map { unchanged.value.palette[Int($0)] }, original.value.indices.map { original.value.palette[Int($0)] })
        XCTAssertEqual(unchanged.value.objects, original.value.objects)
        XCTAssertEqual(unchanged.value.entities, original.value.entities)
        XCTAssertEqual(parent.documentRevision, revision)
        let parentHistory = await parent.document.history()
        XCTAssertEqual(parentHistory, history)
        XCTAssertEqual(parent.statusModel.history, visibleHistory)
        XCTAssertFalse(parent.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        XCTAssertFalse(FileManager.default.fileExists(atPath: placeholder.path))
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertEqual(session.cameraPresentation, camera)
        await session.shutdown()
    }

    func testTemplatePlacesDirectlyIntoWorldAndStructureWithSeparateUndo() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Placement world")])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("drafts").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let parent = try XCTUnwrap(session.editing, session.details)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        try XCTUnwrap(individual.draft).count.edit(3)
        individual.refresh(in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        XCTAssertFalse(individual.canPlace(in: session, target: .structure))
        session.workshop.createEmpty()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.editor)
        let editing = try XCTUnwrap(child.editing, child.details)
        child.openTemplateFields()
        await individual.waitUntilIdle()
        XCTAssertTrue(individual.canPlace(in: child, target: .world))
        individual.place(in: child, target: .world)
        await individual.waitUntilIdle()
        XCTAssertFalse(session.workshop.active)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertFalse(session.application.jigsaw.shown)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(parent.isStamping)
        XCTAssertNil(parent.preview)
        XCTAssertEqual(session.paletteTab, .items)
        XCTAssertFalse(session.canBrushScene)
        XCTAssertFalse(individual.canPlace(in: child, target: .world))
        parent.setPlacementCoordinate(.x, to: 4.25)
        XCTAssertTrue(parent.moveEntityPreview(to: SIMD3(4.25, 2, 4.5)))
        parent.apply()
        await parent.waitForAction()
        XCTAssertEqual(session.paletteTab, .items)
        XCTAssertFalse(session.canBrushScene)
        let placed = AsyncTestCheckpoint(try await parent.document.column(.init(x: 0, z: 0)))
        XCTAssertEqual(placed.value?.entities.last?.data["Item"]?["count"], .int(3))
        parent.undo()
        await parent.waitForAction()
        let parentState = AsyncTestCheckpoint(await parent.document.status())
        XCTAssertFalse(parentState.value.isDirty)
        let restoredPreview = try XCTUnwrap(parent.preview?.placement)
        session.openTemplateFields()
        await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft)
        individual.place(in: session, target: .structure)
        await individual.waitUntilIdle()
        XCTAssertTrue(session.workshop.active)
        XCTAssertNil(child.toolWorkspace)
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertFalse(session.workshop.isJigsawRoom)
        XCTAssertTrue(session.workshop.isolationReturnDocument === session)
        XCTAssertEqual(parent.preview?.placement?.contentID, restoredPreview.contentID)
        XCTAssertEqual(parent.preview?.placement?.origin, restoredPreview.origin)
        XCTAssertEqual(parent.preview?.placement?.clipboard.entities, restoredPreview.clipboard.entities)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(child.paletteTab, .items)
        XCTAssertFalse(child.canBrushScene)
        editing.setPlacementCoordinate(.x, to: 8.25)
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(8.25, 1, 8.5)))
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(child.paletteTab, .items)
        XCTAssertFalse(child.canBrushScene)
        let structure = AsyncTestCheckpoint(try await editing.document.column(.init(x: 0, z: 0)))
        XCTAssertEqual(structure.value?.entities.first?.data["Item"]?["count"], .int(3))
        let structureHistory = await editing.document.history()
        XCTAssertEqual(structureHistory.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let structureState = AsyncTestCheckpoint(await editing.document.status())
        XCTAssertFalse(structureState.value.isDirty)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertFalse(session.application.jigsaw.shown)
        await session.shutdown()
    }

    func testPaintCatalogReplacesTheContentDirectlyAndPreservesUnacceptedObjectData() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.setApplyImmediately(false)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        editing.objectModel.objectNBT = "{id:'minecraft:chest',CustomChest:123L,Items:[]}"
        let source = editing.objectModel.objectNBT
        session.openPalette()
        session.choosePalette("minecraft:player", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.objectModel.drafts.current(.block(point))?.text, source)
        session.choosePalette("minecraft:sheep", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        try editing.stamp(at: BlockPosition(x: 10, y: 1, z: 3))
        await editing.previewWork.wait()
        let proposal = try XCTUnwrap(editing.preview)
        let value = try XCTUnwrap(proposal.validatedEdits().first?.clipboard)
        session.choosePalette("minecraft:stone", kind: .block)
        await session.palettePlacement.wait()
        session.choosePalette("minecraft:player", kind: .player)
        await session.palettePlacement.wait()
        XCTAssertFalse(value.entities?.isEmpty ?? true)
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.paintClipboard)
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:stone")
        XCTAssertEqual(editing.objectModel.drafts.current(.block(point))?.text, source)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(session.individual.draft)
        await session.shutdown()
    }

    func testLateTemplatePreviewMutationAndPlacementPreserveNewerEdits() async throws {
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
        XCTAssertTrue(draft.previewIsCurrent)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        for action in 0..<3 {
            let before = draft.value
            let issueCount = session.issues.issues.count
            if action == 0 { draft.value.text = "{not-valid" }
            let started = expectation(description: "Individual worker held \(action)")
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    gate.wait()
                    return true
                }
            }
            await fulfillment(of: [started], timeout: 5)
            switch action {
            case 0: individual.refresh(in: session)
            case 1:
                draft.count.edit(7)
                individual.refresh(in: session)
            default: individual.place(in: session)
            }
            XCTAssertTrue(individual.busy)
            draft.value = try before.settingCount(11 + action)
            if action == 1 { draft.count.edit(11 + action) }
            XCTAssertFalse(draft.previewIsCurrent)
            XCTAssertTrue(draft.previewStatus.contains("needs updating"))
            gate.signal()
            _ = try await holding.value
            await individual.waitUntilIdle()
            XCTAssertEqual(try SNBT.decode(draft.value.text)["Item"]?["count"], .int(Int32(11 + action)))
            if action == 1 { XCTAssertEqual(draft.count.value, 11 + action) }
            XCTAssertFalse(draft.previewIsCurrent)
            XCTAssertNil(editing.preview)
            XCTAssertTrue(session.templateFieldsShown)
            XCTAssertEqual(session.issues.issues.count, issueCount)
            individual.refresh(in: session)
            await individual.waitUntilIdle()
            XCTAssertTrue(draft.previewIsCurrent)
        }
        individual.discardTemplate(in: session)
        let started = expectation(description: "Catalog category changed while preparing")
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        individual.choose("minecraft:sheep", kind: .entity, in: session)
        individual.catalogKind = .block
        gate.signal()
        _ = try await holding.value
        await individual.waitUntilIdle()
        XCTAssertEqual(individual.kind, .entity)
        XCTAssertEqual(individual.identifier, "minecraft:sheep")
        XCTAssertEqual(individual.catalogKind, .block)
        await session.shutdown()
    }

    func testDiscardedTemplateCannotReplaceTheCurrentObjectThroughAnOldReference() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:stone", kind: .block, in: session)
        await individual.waitUntilIdle()
        let previous = try XCTUnwrap(individual.draft)
        individual.discardTemplate(in: session)
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let current = try XCTUnwrap(individual.draft)
        individual.resume(previous, in: session)
        await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === current)
        XCTAssertEqual(individual.identifier, "minecraft:diamond")
        await session.shutdown()
    }

    func testPaintCatalogWithoutSelectionPlacesOneEntityWithOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        editing.setApplyImmediately(false)
        editing.clear()
        session.openPalette()
        session.choosePalette("minecraft:sheep", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertTrue(session.paintCatalogShown)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(session.individual.draft)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.placement.creatures)
        XCTAssertFalse(editing.placement.blocks)
        editing.stamp(fixture.ray(10.25))
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        editing.apply()
        await editing.waitForAction()
        session.choosePointerTool(.select)
        let placed = try await editing.document.column(.init(x: 0, z: 0))
        let sheep = try XCTUnwrap(placed?.entities.first { $0.id == "minecraft:sheep" })
        XCTAssertEqual(sheep.position, SIMD3(10.25, 1, 2.5))
        XCTAssertEqual(sheep.data["PersistenceRequired"], .byte(1))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(undone?.entities.count, 2)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testLiveEntityNBTStillAppliesAndUndoesThroughSelectData() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fixture.value.entities![0]])).first)
        editing.select(entity)
        session.openDataEditor()
        await editing.waitForDataChange()
        XCTAssertEqual(session.activeDataContext?.target, .entities)
        let root = try SNBT.decode(editing.objectModel.entitiesNBT)
        editing.objectModel.entitiesNBT = try SNBT.encode(
            NBTPath(components: [.key("Entities"), .index(0), .key("CustomCow")]).replacing(in: root, with: .long(73)))
        editing.proposeEntities()
        await editing.waitForDataChange()
        editing.apply()
        await editing.waitForAction()
        let after = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(after?.entities.first?.data["CustomCow"], .long(73))
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(undone?.entities.first?.data["CustomCow"], .long(42))
        await session.shutdown()
    }

    func testIndividualMovesBetweenParentAndWorkshopWithoutLosingTheTemplate() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let individual = session.individual
        let parent = try XCTUnwrap(session.editing)
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        try XCTUnwrap(individual.draft).count.edit(7)
        individual.refresh(in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        try await session.workshop.create(fixture.value, to: fixture.root.appendingPathComponent("child.nbt"), origin: session)
        let child = try XCTUnwrap(session.workshop.editor)
        await child.waitForOpening()
        XCTAssertTrue(child.individual === individual)
        child.openTemplateFields()
        await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft)
        let editing = try XCTUnwrap(child.editing)
        individual.place(in: child)
        await individual.waitUntilIdle()
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertNil(parent.preview)
        XCTAssertEqual(editing.paintClipboard?.entities?.first?["Item"]?["count"], .int(7))
        editing.cancel()
        session.workshop.returnToDocument()
        session.openStructure()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertTrue(individual.draft === draft)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(child.toolWorkspace)
        await session.shutdown()
    }

    func testWorldIndividualEntersANewStructureWithoutAFileDialogAndReturnsWithACopy() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Individual world")])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        var dialogs = 0
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("drafts").path]),
            dialogs: WindowDialogs { _, complete in
                dialogs += 1
                complete(.cancel)
            })
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let parent = try XCTUnwrap(session.editing, session.details)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        try XCTUnwrap(individual.draft).count.edit(3)
        individual.refresh(in: session)
        await individual.waitUntilIdle()
        session.openStructure()
        await session.workshop.waitUntilReady()
        XCTAssertEqual(dialogs, 0)
        let child = try XCTUnwrap(session.workshop.editor)
        let editing = try XCTUnwrap(child.editing, child.details)
        child.openTemplateFields()
        await individual.waitUntilIdle()
        individual.place(in: child)
        await individual.waitUntilIdle()
        editing.setPlacementCoordinate(.x, to: 8.25)
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(8.25, 1, 8.5)))
        editing.apply()
        await editing.waitForAction()
        let placed = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(placed?.entities.first?.data["Item"]?["count"], .int(3))
        let parentState = await parent.document.status()
        XCTAssertFalse(parentState.isDirty)
        session.workshop.returnToDocument()
        session.openStructure()
        XCTAssertTrue(session.workshop.active)
        await session.shutdown()
    }

    func testLateTemplateCannotReplaceAnotherWorkspaceOrReopenedDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:cow", kind: .entity, in: session)
        let request = Task { await individual.waitUntilIdle() }
        session.openMap(.north)
        await request.value
        XCTAssertNil(individual.draft)
        XCTAssertTrue(session.maps.shown)
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        individual.place(in: session)
        session.openMap(.north)
        await individual.waitUntilIdle()
        XCTAssertNil(session.editing?.preview)
        XCTAssertTrue(session.maps.shown)
        session.openTemplateFields()
        let materials = try XCTUnwrap(session.editing?.exportMaterials)
        individual.choose("minecraft:sheep", kind: .entity, in: session)
        session.open(fixture.file, preparedMaterials: materials)
        session.cancelOpening()
        await session.waitForOpening()
        await individual.waitUntilIdle()
        XCTAssertEqual(individual.draft?.identifier, "minecraft:diamond")
        individual.choose("minecraft:sheep", kind: .entity, in: session)
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        await individual.waitUntilIdle()
        XCTAssertEqual(individual.draft?.identifier, "minecraft:diamond")
        XCTAssertNil(session.toolWorkspace)
        await session.shutdown()
    }

    func testPaintCatalogAndEmptyIsolateUseTheWorldItemFormat() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        for version in [3700, 3955] {
            let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(Int32(version)), "LevelName": .string("Items")])])
            try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: scenario.world.appendingPathComponent("level.dat"))
            let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
            let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
            session.open(scenario.world, preparedMaterials: materials)
            await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing, session.details)
            editing.clear()
            session.openPalette()
            session.choosePalette("minecraft:diamond", kind: .item)
            await session.palettePlacement.wait()
            let value = try XCTUnwrap(editing.placement.stamp?.clipboard)
            XCTAssertEqual(value.dataVersion, version)
            if version == 3700 {
                XCTAssertEqual(value.entities?.first?["Item"]?["Count"], .byte(1))
            } else {
                XCTAssertEqual(value.entities?.first?["Item"]?["count"], .int(1))
            }
            session.showIsolate()
            await session.workshop.waitUntilReady()
            XCTAssertEqual(session.workshop.activeEditor?.editing?.structure?.clipboard.dataVersion, version)
            XCTAssertTrue(editing.isStamping)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await session.shutdown()
        }
    }

    func testSavedPlayerUsesSelectDataAndItsOwnSaveWithoutBecomingAPlaceableEntity() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        await session.players.choose(scenario.player.id)
        session.openPlayerDataEditor(tab: .inventory)
        let context = try XCTUnwrap(session.activeDataContext)
        XCTAssertEqual(context.target, .player)
        XCTAssertEqual(context.playerID, scenario.player.id)
        session.players.text = try SNBT.encode(scenario.updated)
        XCTAssertTrue(session.players.hasUnacceptedInput)
        let input = session.players.text
        session.refreshPlayerDataPreview(context)
        await session.playerData.wait()
        await editing.projections.waitUntilIdle()
        XCTAssertTrue(editing.projections.isEntity)
        XCTAssertEqual(session.players.text, input)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        session.closeDataEditor()
        session.openPlayerDataEditor(tab: .inventory)
        XCTAssertEqual(try SNBT.decode(session.players.text), scenario.updated)
        XCTAssertNil(session.individual.draft)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.savePlayerData()
        XCTAssertFalse(session.players.hasUnsavedChanges, session.players.status)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, scenario.updated)
        let data = DataWorkspace(session: session, editing: editing, players: session.players, context: try XCTUnwrap(session.activeDataContext))
        let original = session.players.text
        await session.players.choose(nil)
        XCTAssertEqual(data.text.wrappedValue, original)
        data.text.wrappedValue = "{WrongProfile:1b}"
        XCTAssertEqual(session.players.documentText(for: scenario.player.id), original)
        await session.shutdown()
    }

    func testInspectAndIsolateShortcutsUseTheCanonicalWorkspacesAndRespectTextFocus() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let viewport = MetalViewport(session: session)
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        func key(_ code: UInt16, repeatEvent: Bool = false) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "",
                    charactersIgnoringModifiers: "", isARepeat: repeatEvent, keyCode: code))
        }
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual), editingText: true))
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.structure), editingText: true))
        XCTAssertNil(session.activeDataContext)
        XCTAssertNil(session.toolWorkspace)
        let selection = editing.selection
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual)))
        let context = try XCTUnwrap(session.currentSelectionActions)
        XCTAssertNil(session.activeDataContext)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual, repeatEvent: true)))
        XCTAssertEqual(session.currentSelectionActions?.target, context.target)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.structure)))
        await session.workshop.waitUntilReady()
        XCTAssertTrue(session.workshop.activeEditor?.isIsolatedWorkspace == true)
        XCTAssertEqual(editing.selection, selection)
        await session.shutdown()
    }

    func testItemComponentsCountTypePassengersAndCopyIdentityArePreserved() throws {
        let components: NBT = .compound(["minecraft:custom_data": .compound(["Number": .long(101), "Empty": .list(type: 8, [])])])
        for version in [3700, 3955] {
            var template = try IndividualTemplate.create(kind: .item, identifier: "minecraft:diamond", dataVersion: version)
            guard case .compound(var root) = try SNBT.decode(template.text), case .compound(var stack)? = root["Item"] else { return XCTFail("Item template") }
            stack["components"] = components
            root["Item"] = .compound(stack)
            template = try IndividualTemplate.copy(
                BlockClipboard(
                    dataVersion: version, size: SIMD3(1, 1, 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [.compound(root)]),
                kind: .item)
            template = try template.settingCount(7)
            let clipboard = try template.clipboard()
            let stored = try XCTUnwrap(clipboard.entities?.first?["Item"])
            XCTAssertEqual(stored[version >= 3837 ? "count" : "Count"], version >= 3837 ? .int(7) : .byte(7))
            XCTAssertEqual(stored["components"], components)
            let entities = try EntityTree.translated(clipboard.entities ?? [], by: SIMD3(4.25, 2, 6.5), copy: true)
            XCTAssertNotEqual(entities.first?["UUID"], clipboard.entities?.first?["UUID"])
            XCTAssertEqual(entities.first?["Item"], stored)
        }
        XCTAssertThrowsError(try IndividualTemplate.create(kind: .player, identifier: "minecraft:player", dataVersion: 3955))
        let player = IndividualTemplate(kind: .entity, state: .air, text: "{id:\"minecraft:player\",Pos:[0d,0d,0d]}", dataVersion: 3955)
        XCTAssertThrowsError(try player.clipboard())
    }

    func testPreviewBlockStatePreservesTypedBlockDataAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.selectionModel.information.wait()
        let old = try XCTUnwrap(editing.selectionModel.selectionState)
        let new = try BlockCatalog.resolve("minecraft:chest[facing=east]")
        editing.previewIndividualState(new, expected: old, at: point)
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        editing.apply()
        await editing.waitForAction()
        let changed = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(changed.state(.zero), new)
        XCTAssertEqual(changed.objects.first?.data["CustomChest"], .long(99))
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(undone.state(.zero), old)
        XCTAssertEqual(undone.objects.first?.data["CustomChest"], .long(99))
        await fixture.session.shutdown()
    }
}
