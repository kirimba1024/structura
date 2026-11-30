import Document
import Editing
import Formats
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EditorInteractionHistoryTests: XCTestCase {
    func testUndoAndRedoOfAPaintStrokeKeepTheCurrentClearInsideFlag() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 8, y: 0, z: 2)
        let area = BlockSelection(point, point)
        editing.choosePointerTool(.paint)
        editing.brushModel.brushRadius = 0
        editing.brushModel.placeBlocks = false
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.materialModel.replacement.clearInside = false
        editing.setApplyImmediately(true)
        editing.beginStroke(fixture.ray(8.5))
        editing.releaseStroke()
        await editing.waitForStroke()
        await settle(session)
        let drawn = try await editing.document.readSelection(area)
        XCTAssertEqual(drawn.state(.zero)?.name, "minecraft:glass")
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)

        editing.selectionModel.shape = .shell
        editing.materialModel.replacement.clearInside = true
        editing.undo()
        await settle(session)
        let undone = try await editing.document.readSelection(area)
        XCTAssertEqual(undone.state(.zero)?.name, "minecraft:stone")
        XCTAssertTrue(editing.materialModel.replacement.clearInside)
        editing.redo()
        await settle(session)
        let redone = try await editing.document.readSelection(area)
        XCTAssertEqual(redone.state(.zero)?.name, "minecraft:glass")
        XCTAssertTrue(editing.materialModel.replacement.clearInside)
        await session.shutdown()
    }

    func testNavigationSelectionSettingsAndDraftsKeepDocumentHistoryAndRedo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await settle(session)
        editing.undo()
        await settle(session)
        let history = editing.statusModel.history
        let revision = editing.documentRevision
        XCTAssertTrue(history.cursor == 0 && editing.statusModel.canRedo)
        editing.choose(.init(x: 2, y: 1, z: 2), extending: false)
        editing.choose(.init(x: 4, y: 2, z: 3), extending: true)
        session.choosePointerTool(.erase)
        editing.brushModel.brushWidth = 13
        editing.brushModel.eraseCreatures = true
        session.showWorkspace(.tools(.history))
        session.showScene(tool: .paint)
        session.paletteTab = .items
        let browser = try XCTUnwrap(session.paletteBrowsers[.items])
        browser.search = "diamond"
        browser.models = true
        session.viewOptions.surfaceGrid = true
        editing.search.text = "minecraft:chest"
        session.wiki.open(articleID: "minecraft:stone")
        session.effectPlayback.toggle()
        editing.objectModel.nbtValue = "unaccepted input"
        await settle(session)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertFalse(editing.statusModel.isDirty)
        editing.redo()
        await settle(session)
        let value = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(value.state(.zero)?.name, "minecraft:gold_block")
        XCTAssertEqual(editing.brushModel.brushWidth, 13)
        XCTAssertEqual(browser.search, "diamond")
        XCTAssertEqual(editing.search.text, "minecraft:chest")
        XCTAssertTrue(session.viewOptions.surfaceGrid)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testPreparedAndCancelledTransformsCreateNoStepsAndApplyHasOneDataUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        let area = BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 6, y: 2, z: 6))
        editing.select(area)
        let before = await editing.document.snapshot().stateDigest
        editing.blockTransform.move(area.lower + SIMD3(6, 0, 0), in: editing)
        editing.blockTransform.finish(in: editing)
        await settle(session)
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        editing.undo()
        await settle(session)
        XCTAssertNotNil(editing.preview)
        editing.cancel()
        await settle(session)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        editing.blockTransform.move(area.lower + SIMD3(6, 0, 0), in: editing)
        editing.blockTransform.finish(in: editing)
        await settle(session)
        editing.apply()
        await settle(session)
        let accepted = await editing.document.snapshot().stateDigest
        XCTAssertNotEqual(accepted, before)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.brushModel.placeBlocks = false
        editing.brushModel.brushWidth = 7
        editing.undo()
        await settle(session)
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone, before)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.blockTransform.active)
        XCTAssertEqual(editing.brushModel.brushWidth, 7)
        XCTAssertFalse(editing.brushModel.placeBlocks)
        editing.redo()
        await settle(session)
        let redone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(redone, accepted)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testNBTInputAndPreviewDoNotDuplicateTheAcceptedDataChange() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForDataChange()
        let original = try Data(contentsOf: fixture.file)
        let changed = try NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(123))
        editing.objectModel.objectNBT = try SNBT.encode(changed)
        editing.proposeNBT()
        await settle(session)
        XCTAssertNotNil(editing.previewDataInput)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        editing.apply()
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await settle(session)
        let undone = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(undone.objects.first?.data["CustomChest"], .long(99))
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.previewDataInput)
        editing.redo()
        await settle(session)
        let redone = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(redone.objects.first?.data["CustomChest"], .long(123))
        XCTAssertNil(editing.preview)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testSaveKeepsOneStepAndUndoChangesMemoryUntilTheNextExplicitSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let area = BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 1, y: 1, z: 1))
        editing.perform { document, id in try await document.fill(area, with: .init(name: "minecraft:glass", properties: [:]), id: id) }
        await editing.waitForAction()
        try await editing.saveAccepted(refreshView: false)
        let saved = try Data(contentsOf: fixture.file)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertFalse(editing.hasUnsavedChanges)
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: fixture.file), saved)
        editing.redo()
        await editing.waitForAction()
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        await fixture.session.shutdown()
    }

    func testPlayerDraftInputBlocksDataTravelWithoutBecomingAnUndoStep() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let players = session.players
        players.world = scenario.player.world
        await players.reload()
        _ = await players.choose(scenario.player.id)
        let before = players.text
        let value = try NBTPath("CustomPlayer").replacing(in: scenario.player.player, with: .long(77))
        let after = try SNBT.encode(value)
        session.dataWork.accept { _ in
            XCTAssertTrue(players.replaceData(scenario.player.id, expected: before, text: after, typeSource: value))
            await session.recordPlayerChange(
                player: scenario.player.replacing(value), before: before, after: after, editing: editing, beforeValue: scenario.player.player)
        }
        await session.waitForDataAcceptance()
        let inventory = players.inventoryInput(for: scenario.player.id)
        let input = inventory.editor(key: "Inventory", path: [], dataVersion: 3955)
        input.item = "minecraft:diamond"
        input.countText = "7"
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertTrue(players.hasPendingInput(for: scenario.player.id))
        editing.undo()
        await settle(session)
        XCTAssertEqual(players.text, after)
        XCTAssertEqual(editing.statusModel.history.cursor, 1)
        inventory.discard()
        editing.undo()
        await settle(session)
        XCTAssertEqual(players.text, before, editing.statusModel.message)
        XCTAssertEqual(editing.statusModel.history.cursor, 0)
        editing.redo()
        await settle(session)
        XCTAssertEqual(players.text, after)
        let context = try XCTUnwrap(session.historyContext)
        context.beginSourceRead()
        XCTAssertFalse(editing.canNavigateHistory)
        editing.brushModel.brushWidth = 9
        let refreshed = await players.refreshCatalog(revertingChanges: true)
        let changedProfiles = try XCTUnwrap(refreshed)
        editing.editHistory.discardPlayerActions(for: changedProfiles)
        editing.updateHistoryStatus()
        context.endSourceRead()
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(editing.brushModel.brushWidth, 9)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    func testReplacingTheDocumentReleasesHistoryContextAndRejectsOldActions() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let previous = try XCTUnwrap(session.editing)
        weak let context = session.historyContext
        session.open(fixture.file, preparedMaterials: previous.exportMaterials)
        await session.waitForOpening()
        let current = try XCTUnwrap(session.editing)
        XCTAssertFalse(current === previous)
        XCTAssertNil(context)
        XCTAssertTrue(previous.retired)
        previous.undo()
        await previous.waitForAction()
        previous.brushModel.brushWidth = 23
        await settle(session)
        XCTAssertTrue(current.statusModel.history.entries.isEmpty)
        XCTAssertEqual(current.brushModel.brushWidth, 1)
        await session.shutdown()
    }

    private func settle(_ session: DocumentSession) async {
        guard let editing = session.editing else { return }
        await editing.waitForSelection()
        await editing.waitForAction()
        await editing.previewWork.wait()
        await editing.rotationWork.wait()
    }
}
