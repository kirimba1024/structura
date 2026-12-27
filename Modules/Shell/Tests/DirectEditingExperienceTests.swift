import DataEditing
import Document
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class DirectEditingExperienceTests: XCTestCase {
    func testStructureOrbitAndZoomKeepTheModelInViewWithoutEditingIt() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        let center = (bounds.lower.vector + bounds.upper.vector) / 2 + 0.5
        session.frameSelection()
        await session.waitForFraming()
        let before = simd_length(session.camera.position - center)
        session.orbitStructure(dx: 300, dy: 20, time: 1)
        XCTAssertEqual(simd_length(session.camera.position - center), before, accuracy: 0.0001)
        let toward = simd_normalize(center - session.camera.position)
        XCTAssertLessThan(simd_length(toward - SIMD3<Double>(session.camera.forward)), 0.0001)
        session.zoomStructure(factor: 0.5, time: 2)
        XCTAssertEqual(simd_length(session.camera.position - center), before * 0.5, accuracy: 0.0001)
        session.zoomStructure(factor: 0.000001, time: 3)
        XCTAssertEqual(simd_length(session.camera.position - center), 0.5, accuracy: 0.0001)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testNewStructureBuildsTenBlocksWithoutApplyAndKeepsUndoSaveAndReopen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        fixture.session.setApplyImmediately(true)
        fixture.session.workshop.createEmpty()
        await fixture.session.workshop.waitUntilReady()
        let session = try XCTUnwrap(fixture.session.workshop.editor)
        let editing = try XCTUnwrap(session.editing)
        XCTAssertTrue(session.isFlying)
        session.choosePointerTool(.paint)
        XCTAssertTrue(session.cursorMode)
        XCTAssertTrue(editing.brushModel.applyImmediately)
        XCTAssertEqual(editing.brushModel.pointerTool, .paint)
        for x in 0..<10 { await paint(editing, at: BlockPosition(x: x, y: 0, z: 2)) }
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.entries.count, 10)
        let last = BlockPosition(x: 9, y: 0, z: 2)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(last, last)))
        XCTAssertTrue(undone.value.state(.zero)?.isAir == true)
        editing.redo()
        await editing.waitForAction()
        let file = fixture.root.appendingPathComponent("Ten blocks.nbt")
        try await editing.saveAccepted(destination: file)
        let saved = AsyncTestCheckpoint(try StructureFormat.read(file))
        for x in 0..<10 { XCTAssertEqual(saved.value.state(BlockPosition(x: x, y: 0, z: 2))?.name, "minecraft:stone") }
        session.open(file, preparedMaterials: editing.exportMaterials)
        await session.waitForOpening()
        XCTAssertTrue(session.editing?.brushModel.applyImmediately == true)
        XCTAssertTrue(session.isFlying)
        XCTAssertFalse(session.editing?.hasUnsavedChanges == true)
        await fixture.session.shutdown()
    }

    func testNewStructureHoverAndPaintReachBothSidesOfAxesAndDistantChunks() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        fixture.session.setApplyImmediately(true)
        fixture.session.workshop.createEmpty()
        await fixture.session.workshop.waitUntilReady()
        let session = try XCTUnwrap(fixture.session.workshop.editor)
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        let before = try XCTUnwrap(editing.documentBounds)
        let points = [BlockPosition(x: -33, y: 0, z: 4), .init(x: 48, y: 0, z: 4), .init(x: 4, y: 0, z: -33), .init(x: 4, y: 0, z: 48)]
        for point in points {
            let ray = session.sceneRay(BlockRay(origin: point.vector + SIMD3(0.5, 20, 0.5), direction: SIMD3(0, -1, 0)))
            session.hover(ray)
            await session.inspection.waitUntilIdle()
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            XCTAssertEqual(editing.brushHoverPoint, point)
            XCTAssertEqual(editing.placement.hint?.extent.lower, point)
            XCTAssertNotNil(editing.presentedPreview?.render, editing.previewDetail)
            XCTAssertEqual(editing.documentBounds, before)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        }
        for point in points { await paint(editing, at: point) }
        XCTAssertEqual(editing.statusModel.history.entries.count, points.count, editing.statusModel.message)
        let grown = try XCTUnwrap(editing.documentBounds)
        for point in points {
            XCTAssertTrue(grown.contains(point))
            let value = try await editing.document.readSelection(BlockSelection(point, point))
            XCTAssertEqual(value.state(.zero)?.name, "minecraft:stone")
        }
        for _ in points {
            editing.undo()
            await editing.waitForAction()
        }
        XCTAssertEqual(editing.documentBounds, before)
        for _ in points {
            editing.redo()
            await editing.waitForAction()
        }
        let file = fixture.root.appendingPathComponent("Distant blocks.nbt")
        try await editing.saveAccepted(destination: file)
        let saved = try StructureFormat.read(file)
        for point in points { XCTAssertEqual(saved.state(point - grown.lower)?.name, "minecraft:stone") }
        await fixture.session.shutdown()
    }

    func testSaveCommandAcceptsNewChestQuantityAndNameTogetherWithOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        fixture.session.setApplyImmediately(true)
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 3, y: 1, z: 4)
        let originalFile = try Data(contentsOf: fixture.file)
        editing.choosePointerTool(.paint)
        editing.chooseMaterial("minecraft:chest")
        editing.brushModel.placeBlocks = true
        await paint(editing, at: point)
        let initial = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        editing.choosePointerTool(.select)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        fixture.session.openDataEditor(tab: .inventory)
        await editing.waitForAction()
        let draft = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        let quantity = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        quantity.choose(0, entries: [:])
        quantity.item = "minecraft:apple"
        quantity.countText = "3"
        await draft.properties.refresh(draft.text, dataVersion: 3955)
        let name = try XCTUnwrap(draft.properties.fields.first { $0.path == [.key("CustomName")] })
        draft.properties.edit("Lunch", property: name)
        let previousHistory = editing.statusModel.history.entries.count
        XCTAssertEqual(try Data(contentsOf: fixture.file), originalFile)
        XCTAssertNil(EditorCommand.apply.disabledReason(in: fixture.session))
        EditorCommand.apply.perform(in: fixture.session)
        await fixture.session.waitForDataAcceptance()
        await editing.waitForAction()
        XCTAssertEqual(try Data(contentsOf: fixture.file), originalFile)
        XCTAssertNil(EditorCommand.save.disabledReason(in: fixture.session))
        EditorCommand.save.perform(in: fixture.session)
        await fixture.session.waitForDataAcceptance()
        await editing.waitForAcceptedWrites()
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        XCTAssertFalse(editing.statusModel.isDirty, editing.statusModel.fileMessage)
        XCTAssertEqual(editing.statusModel.history.entries.count, previousHistory + 1)
        let changed = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        let chest = try XCTUnwrap(changed.value.objects.first)
        XCTAssertEqual(chest.data["Items"]?.items.first?["id"], .string("minecraft:apple"))
        XCTAssertEqual(chest.data["Items"]?.items.first?["count"], .int(3))
        XCTAssertEqual(NBTProperties.componentText(try XCTUnwrap(chest.data["CustomName"]?.text)), "Lunch")
        let saved = try StructureFormat.read(fixture.file)
        let savedChest = try XCTUnwrap(saved.objects.first { $0.position == point })
        XCTAssertEqual(savedChest.data["Items"], chest.data["Items"])
        XCTAssertEqual(NBTProperties.componentText(try XCTUnwrap(savedChest.data["CustomName"]?.text)), "Lunch")
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(undone.value.state(.zero)?.name, "minecraft:chest")
        XCTAssertEqual(undone.value.objects, initial.value.objects)
        await fixture.session.shutdown()
    }

    func testPlayerSaveAllIncludesUnacceptedFriendlyFieldsAndPreservesTheRest() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.reload()
        let original = try XCTUnwrap(players.selected)
        let input = players.propertyInput(for: original.id)
        await input.refresh(players.text, player: true, dataVersion: original.dataVersion)
        let health = try XCTUnwrap(input.fields.first { $0.title == "Health" })
        input.edit("9.25", property: health)
        XCTAssertTrue(players.hasUnacceptedInput)
        XCTAssertEqual(players.profilesForSaveAll.map(\.id), [original.id])
        XCTAssertFalse(players.hasUnsavedChanges)
        XCTAssertEqual(players.dirtyCount, 0)
        try await players.saveAll()
        XCTAssertFalse(players.hasUnacceptedInput)
        XCTAssertFalse(players.hasUnsavedChanges)
        let saved = try XCTUnwrap(PlayerStorage.catalog(scenario.world).items.first { $0.id == original.id })
        XCTAssertEqual(saved.player, try NBTProperties.replacing(original.player, property: health, text: "9.25"))
    }

    func testSaveCommandWritesTheVisiblePlayerAndRefusesAnotherProfile() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        await fixture.open()
        let session = fixture.session
        let originalFile = try Data(contentsOf: fixture.file)
        session.players.world = scenario.world
        await session.players.reload()
        let original = try XCTUnwrap(session.players.selected)
        let input = session.players.propertyInput(for: original.id)
        await input.refresh(session.players.text, player: true, dataVersion: original.dataVersion)
        let health = try XCTUnwrap(input.fields.first { $0.title == "Health" })
        input.edit("8.75", property: health)
        session.openPlayerDataEditor()
        XCTAssertTrue(EditorCommand.save.enabled(in: session))
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertFalse(session.players.hasUnsavedChanges)
        let saved = try XCTUnwrap(PlayerStorage.catalog(scenario.world).items.first { $0.id == original.id })
        XCTAssertEqual(saved.player, try NBTProperties.replacing(original.player, property: health, text: "8.75"))
        XCTAssertEqual(try Data(contentsOf: fixture.file), originalFile)
        session.showWorkspace(.data(DataEditorContext(target: .player, title: "Another player", playerID: "another-profile")))
        XCTAssertFalse(EditorCommand.save.enabled(in: session))
        session.showWorkspace(.data(DataEditorContext(target: .player, title: original.name, playerID: original.id)))
        session.editing?.retire()
        XCTAssertFalse(EditorCommand.save.enabled(in: session))
        await session.shutdown()
    }

    func testInvalidInventoryApplyKeepsInputAndExplainsTheFailureAfterAPreviousSave() async throws {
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
        input.choose(0, entries: [:])
        input.item = "minecraft:apple"
        input.countText = "wrong"
        editing.statusModel.fileMessage = "Saved"
        let before = try Data(contentsOf: fixture.file)
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        XCTAssertTrue(input.hasInputChanges)
        XCTAssertEqual(input.countText, "wrong")
        XCTAssertTrue(editing.statusModel.fileMessage.contains("Quantity"), editing.statusModel.fileMessage)
        XCTAssertEqual(try Data(contentsOf: fixture.file), before)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testEntityPropertiesApplyDirectlyWithoutChangingOtherEntitiesOrForeignFields() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        var nodes = try XCTUnwrap(fixture.value.entities)
        guard case .compound(var fields) = nodes[0] else { return XCTFail("Entity") }
        fields["Health"] = .float(20)
        nodes[0] = .compound(fields)
        let original = fixture.value
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: original.dataVersion, size: original.size, palette: original.palette, indices: original.indices, objects: original.objects,
                entities: nodes), to: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, nodes)).first)
        editing.select(entity)
        session.openDataEditor()
        await editing.settleCurrentAction()
        let request = try XCTUnwrap(editing.selectionRequest)
        let input = try XCTUnwrap(editing.objectModel.dataInput.current(.entities(request))?.properties)
        await input.refresh(editing.objectModel.entitiesNBT, entities: true, dataVersion: 3955)
        for (key, value) in [("Health", "9.5"), ("CustomName", "Bess"), ("Invulnerable", "1"), ("NoAI", "1")] {
            let field = try XCTUnwrap(input.fields.first { $0.path == [.key("Entities"), .index(0), .key(key)] }, key)
            input.edit(value, property: field)
        }
        try await editing.acceptObjectData(entities: true)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        XCTAssertEqual(editing.selectedEntity?.data["Health"], .float(9.5))
        XCTAssertEqual(editing.selectedEntity?.data["Invulnerable"], .byte(1))
        XCTAssertEqual(editing.selectedEntity?.data["NoAI"], .byte(1))
        XCTAssertEqual(editing.selectedEntity?.data["CustomCow"], .long(42))
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        try await editing.saveAccepted()
        let saved = try XCTUnwrap(StructureFormat.read(fixture.file).entities)
        XCTAssertEqual(saved[1], nodes[1])
        XCTAssertEqual(saved[0]["Health"], .float(9.5))
        XCTAssertEqual(NBTProperties.componentText(try XCTUnwrap(saved[0]["CustomName"]?.text)), "Bess")
        XCTAssertEqual(saved[0]["CustomCow"], .long(42))
        XCTAssertEqual(saved[0]["Invulnerable"], .byte(1))
        XCTAssertEqual(saved[0]["NoAI"], .byte(1))
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity?.data["Health"], .float(20))
        XCTAssertNil(editing.selectedEntity?.data["CustomName"])
        XCTAssertNil(editing.selectedEntity?.data["Invulnerable"])
        XCTAssertNil(editing.selectedEntity?.data["NoAI"])
        await session.shutdown()
    }

    func testPlaceStructureStartsPlacementWithBlocksAndEntitiesInTheDestination() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = try XCTUnwrap(fixture.session.editing)
        fixture.session.setApplyImmediately(false)
        parent.selectDocument()
        await parent.waitForSelection()
        try await fixture.session.workshop.create(fixture.value, to: fixture.root.appendingPathComponent("placed.nbt"))
        try await fixture.session.workshop.placeInDocument()
        XCTAssertFalse(fixture.session.workshop.active)
        XCTAssertTrue(parent.canPaintStructure)
        XCTAssertNil(parent.preview)
        await fixture.pinStructure(fixture.ray(16.5), in: parent)
        let plan = try XCTUnwrap(parent.preview?.placement)
        XCTAssertTrue(plan.blocks)
        XCTAssertTrue(plan.creatures)
        XCTAssertEqual(plan.clipboard.entities, fixture.value.entities)
        XCTAssertEqual(plan.clipboard.state(.zero), fixture.value.state(.zero))
        parent.cancel()
        XCTAssertNil(parent.preview)
        XCTAssertTrue(parent.statusModel.history.entries.isEmpty)
        await fixture.session.shutdown()
    }

    private func paint(_ editing: EditingSession, at point: BlockPosition) async {
        let ray = BlockRay(origin: SIMD3(Double(point.x) + 0.5, Double(point.y) + 6, Double(point.z) + 0.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForBrushGestures()
        XCTAssertNil(editing.preview, editing.statusModel.message)
    }
}
