import AppKit
import DataEditing
import DataUI
import Document
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class UserScenarioRepairTests: XCTestCase {
    private final class PlayersHostWindow: NSWindow {
        var playersSheet: NSWindow?
        override var attachedSheet: NSWindow? { playersSheet }
    }

    private final class ReloadAnswer {
        var value = NSApplication.ModalResponse.alertSecondButtonReturn
        var presentations = 0
    }
    func testCurrentInputMustBeAppliedBeforeSaveAndDoesNotReturnAfterChangingTargets() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let chest = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(chest, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        let fields = NBTFieldSession(worker: editing.files)
        editing.objectModel.objectNBT = try await fields.replacing(editing.objectModel.objectNBT, at: [.key("CustomChest")], with: "101", player: false)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertFalse(session.exit.hasUnsavedChanges)
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        do {
            try await editing.saveAccepted()
            XCTFail("Current input must be explicitly applied or cancelled")
        } catch { XCTAssertTrue(error.localizedDescription.contains("current data operation")) }
        let allowed = await session.confirmClose()
        XCTAssertFalse(allowed)
        editing.choose(.zero, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        XCTAssertFalse(editing.hasUnsavedChanges)
        editing.replacePreview(
            .edit(
                RegionEdit(selection: BlockSelection(.zero, .zero), state: BlockState(name: "minecraft:gold_block", properties: [:])), label: "Another block"),
            accepting: editing.previewDataInput)
        editing.apply()
        await editing.waitForAction()
        editing.choose(chest, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(99))
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"], .long(99))
        editing.objectModel.objectNBT = try await fields.replacing(editing.objectModel.objectNBT, at: [.key("CustomChest")], with: "101", player: false)
        editing.proposeNBT()
        await editing.waitForAction()
        editing.apply()
        await editing.waitForAction()
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        try await editing.saveAccepted()
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"], .long(101))
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(chest.column)
        XCTAssertEqual(undone?.blockEntities.first?.data["CustomChest"], .long(99))
        await session.shutdown()
    }

    func testLateDiscardCannotEraseANewerNBTDraft() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let shown = expectation(description: "Close sheet")
        var reply: WindowDialogs.Completion?
        let dialogs = WindowDialogs(presenter: { _, completion in
            reply = completion
            shown.fulfill()
        })
        let session = DocumentSession(options: fixture.session.options, dialogs: dialogs)
        session.open(fixture.file)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "99L", with: "101L")
        let closing = Task { await session.confirmClose() }
        await fulfillment(of: [shown], timeout: 5)
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "101L", with: "102L")
        reply?(.alertSecondButtonReturn)
        let accepted = await closing.value
        XCTAssertFalse(accepted)
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(102))
        await session.shutdown()
    }

    func testInventorySelectsTheActualListAndOwnerWithoutCreatingAnotherList() throws {
        let item: NBT = .compound(["id": .string("minecraft:diamond"), "count": .int(4), "Slot": .byte(0), "Custom": .long(99)])
        let first: NBT = .compound(["id": .string("minecraft:cow")])
        let second: NBT = .compound(["id": .string("minecraft:donkey"), "Inventory": .list(type: 10, [item])])
        let root: NBT = .compound(["Entities": .list(type: 10, [first, second])])
        let targets = try InventoryTargets.read(root, entities: true)
        XCTAssertEqual(targets.count, 1)
        let target = try XCTUnwrap(targets.first)
        XCTAssertEqual(target.key, "Inventory")
        XCTAssertEqual(target.path, [.key("Entities"), .index(1)])
        let path = NBTPath(components: target.path)
        let owner = try XCTUnwrap(path.value(in: root))
        XCTAssertEqual(try InventoryEditing.items(owner, key: target.key).count, 1)
        let edited = try InventoryEditing.update(owner, slot: 0, item: "minecraft:stone", count: 7, dataVersion: 3955, key: target.key)
        let updated = try path.replacing(in: root, with: edited)
        XCTAssertNil(edited["Items"])
        XCTAssertEqual(edited["Inventory"]?.items.first?["Custom"], .long(99))
        XCTAssertEqual(updated["Entities"]?.items.first, first)
        let both: NBT = .compound(["id": .string("minecraft:donkey"), "Inventory": .list(type: 10, [item]), "Items": .list(type: 10, [])])
        XCTAssertEqual(try InventoryTargets.read(both, entities: false).map(\.key), ["Items", "Inventory"])
    }

    func testSelectedEntityFieldsUseDocumentCoordinatesAndCanCrossColumns() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fixture.value.entities![0]])).first)
        editing.select(entity)
        editing.inspectEntities(reload: false)
        await editing.settleCurrentAction()
        let root = try SNBT.decode(editing.objectModel.entitiesNBT)
        XCTAssertEqual(try EntityTree.position(root["Entities"]!.items[0]), entity.position)
        let path = NBTPath(components: [.key("Entities"), .index(0), .key("Pos"), .index(0)])
        editing.objectModel.entitiesNBT = try SNBT.encode(path.replacing(in: root, with: .double(20.25)))
        editing.proposeEntities()
        await editing.settleCurrentAction()
        XCTAssertNotNil(editing.preview, editing.statusModel.fileMessage)
        editing.apply()
        await editing.waitForAction()
        let moved = try await editing.document.column(ColumnAddress(x: 1, z: 0))
        XCTAssertEqual(moved?.entities.first?.position.x, 20.25)
        XCTAssertEqual(editing.selectedEntity?.position.x, 20.25)
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        editing.undo()
        await editing.waitForAction()
        let original = try await editing.document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(original?.entities.count, 2)
        await fixture.session.shutdown()
    }

    func testEmptyStructurePaintUsesAnExplicitPlaneWithPreviewUndoAndSave() async throws {
        let fixture = try emptyStructureFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(false)
        editing.choosePointerTool(.paint)
        editing.materialModel.blockIdentifier = "minecraft:stone"
        let ray = AsyncTestCheckpoint(BlockRay(origin: SIMD3(8.5, 30, 8.5), direction: SIMD3(0, -1, 0)))
        editing.beginStroke(ray.value)
        editing.releaseStroke(ray.value)
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        editing.apply()
        await editing.waitForAction()
        let region = BlockSelection(BlockPosition(x: 8, y: 0, z: 8), BlockPosition(x: 8, y: 0, z: 8))
        let painted = try await editing.document.readSelection(SelectionRequest(selection: region))
        XCTAssertEqual(painted.value.state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(SelectionRequest(selection: region))
        XCTAssertEqual(undone.value.state(.zero), .air)
        editing.redo()
        await editing.waitForAction()
        try await editing.saveAccepted()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(region.lower)?.name, "minecraft:stone")
        await fixture.session.shutdown()
    }

    private func emptyStructureFixture() throws -> EditorFeedbackFixture {
        let fixture = try EditorFeedbackFixture()
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(16, 16, 16), palette: [.air], indices: Array(repeating: 0, count: 4096), objects: [])
        try StructureFormat.write(value, to: fixture.file)
        return fixture
    }

    func testExportAndLaterSaveKeepTheOriginalTargetWithoutSaveCopy() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let menu = ApplicationMenu(session: fixture.session)
        let fileMenu = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu)
        XCTAssertNil(fileMenu.item(withTitle: "Save copy…"))
        XCTAssertNil(fileMenu.item(withTitle: "Save as…"))
        let destination = fixture.root.appendingPathComponent("copy.nbt")
        let source = try XCTUnwrap(editing.structure)
        try source.export(fixture.value, to: destination)
        let point = BlockPosition.zero
        editing.replacePreview(
            .edit(
                RegionEdit(selection: BlockSelection(point, point), state: BlockState(name: "minecraft:gold_block", properties: [:])), label: "Change original"),
            accepting: editing.previewDataInput)
        editing.apply()
        await editing.waitForAction()
        try await editing.saveAccepted()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point)?.name, "minecraft:gold_block")
        XCTAssertEqual(try StructureFormat.read(destination).state(point)?.name, "minecraft:stone")
        await fixture.session.shutdown()
    }

    private func playerSession(_ scenario: PlayerSaveScenario, dialogs: WindowDialogs = WindowDialogs()) async throws -> DocumentSession {
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("drafts").path]), dialogs: dialogs)
        let materials = try TestResources.java1211Materials()
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
        await session.players.choose(scenario.player.id)
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        return session
    }

    private func movePlayer(_ session: DocumentSession, by distance: Double) async throws {
        let editing = try XCTUnwrap(session.editing)
        session.scenePlayer.selectDisplayed(editing: editing)
        session.entityTransform.activate(in: session)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position.x += distance
        session.entityTransform.update(pose, in: session)
        await session.entityTransform.waitUntilIdle()
        await session.entityTransform.applyPlayer(in: session)
    }

    func testPlayerApplyHasUndoWithoutAnyWorldEditsAndSaveUpdatesTheScene() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = try await playerSession(scenario)
        let editing = try XCTUnwrap(session.editing)
        try await movePlayer(session, by: 1)
        XCTAssertTrue(EditorCommand.undo.enabled(in: session))
        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        XCTAssertEqual(session.scenePlayer.entity?.position, scenario.player.position)
        XCTAssertEqual(try SNBT.decode(session.players.text).preservingEmptyListTypes(from: scenario.player.player), scenario.player.player)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        EditorCommand.redo.perform(in: session)
        await editing.waitForAction()
        guard case .compound(var fields) = try SNBT.decode(session.players.text) else { return XCTFail("Player compound") }
        guard case .compound(var expected) = scenario.player.player else { return XCTFail("Original player compound") }
        expected["Pos"] = .list(type: 6, [.double(9.25), .double(70.5), .double(-9.75)])
        XCTAssertEqual(try NBT.compound(fields).preservingEmptyListTypes(from: scenario.player.player), .compound(expected))
        fields["Pos"] = .list(type: 6, [.double(10.25), .double(70.5), .double(-9.75)])
        expected["Pos"] = fields["Pos"]
        session.players.text = try SNBT.encode(.compound(fields))
        await session.savePlayerData()
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.position?.x, 10.25)
        XCTAssertEqual(session.scenePlayer.entity?.position.x, 10.25)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, .compound(expected))
        await session.shutdown()
    }

    func testClearHistoryKeepsBlockAndPlayerChangesAndOnlyFutureActionsCanBeUndone() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = try await playerSession(scenario)
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.replacePreview(
            .edit(RegionEdit(selection: BlockSelection(point, point), state: .air), label: "Erase block"), accepting: editing.previewDataInput)
        editing.apply()
        await editing.waitForAction()
        try await movePlayer(session, by: 1)
        let expected = editing.statusModel.history
        let draft = session.players.text
        XCTAssertEqual(expected.entries.count, 2)
        XCTAssertEqual(expected.worldActions, 1)
        XCTAssertEqual(Set(expected.entries.compactMap(\.commandID)).count, 2)
        editing.clearHistory(expected)
        XCTAssertTrue(editing.busy)
        XCTAssertEqual(editing.statusModel.message, "Clearing history…")
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertFalse(editing.canClearHistory)
        XCTAssertFalse(EditorCommand.undo.enabled(in: session))
        XCTAssertFalse(EditorCommand.redo.enabled(in: session))
        XCTAssertEqual(session.players.text, draft)
        XCTAssertTrue(session.players.hasUnsavedChanges)
        let column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        try await movePlayer(session, by: 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(session.players.text, draft)
        XCTAssertFalse(EditorCommand.undo.enabled(in: session))
        await session.shutdown()
    }

    func testHistoryConfirmationCannotClearANewerPlayerBranch() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = try await playerSession(scenario)
        let editing = try XCTUnwrap(session.editing)
        try await movePlayer(session, by: 1)
        try await movePlayer(session, by: 1)
        let expected = editing.statusModel.history
        editing.undo()
        await editing.waitForAction()
        try await movePlayer(session, by: 1)
        let current = editing.statusModel.history
        let draft = session.players.text
        XCTAssertEqual(current.cursor, expected.cursor)
        XCTAssertEqual(current.entries.count, expected.entries.count)
        XCTAssertNotEqual(current, expected)
        editing.clearHistory(expected)
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history, current)
        XCTAssertEqual(session.players.text, draft)
        XCTAssertTrue(editing.statusModel.message.contains("History changed"))
        await session.shutdown()
    }

    func testUndoRedoAndHistoryFollowTheOrderOfBlockAndPlayerActions() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = try await playerSession(scenario)
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let region = BlockSelection(point, point)
        editing.replacePreview(.edit(RegionEdit(selection: region, state: .air), label: "Erase block"), accepting: editing.previewDataInput)
        editing.apply()
        await editing.waitForAction()
        try await movePlayer(session, by: 1)
        XCTAssertEqual(editing.statusModel.history.entries.count, 2)
        EditorCommand.undo.perform(in: session)
        await editing.waitForAction()
        var column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(session.scenePlayer.entity?.position, scenario.player.position)
        editing.undo()
        await editing.waitForAction()
        column = try await editing.document.column(point.column)
        XCTAssertNotEqual(column?.sections[0]?.state(1, 1, 1), .air)
        editing.restoreHistory(to: 2)
        await editing.waitForAction()
        XCTAssertEqual(session.scenePlayer.entity?.position.x, scenario.player.position!.x + 1)
        column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        editing.undo()
        await editing.waitForAction()
        editing.undo()
        await editing.waitForAction()
        editing.replacePreview(
            .edit(RegionEdit(selection: region, state: BlockState(name: "minecraft:gold_block", properties: [:])), label: "New branch"),
            accepting: editing.previewDataInput)
        editing.apply()
        await editing.waitForAction()
        XCTAssertFalse(EditorCommand.redo.enabled(in: session))
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        await session.shutdown()
    }

    func testPlayerReloadPreservesAppliedChangesAndExplicitDiscardCanBeCancelled() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let secondFile = scenario.file.deletingLastPathComponent().appendingPathComponent("22345678-1234-1234-1234-123456789abc.dat")
        var secondRoot = try SaveWorldFixture.fields(scenario.player.root)
        secondRoot["Name"] = .string("Bea")
        try Deflater.encode(NBTWriter.encode(.compound(secondRoot)), gzip: true).write(to: secondFile)
        let answer = ReloadAnswer()
        let host = PlayersHostWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        let playersSheet = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        host.playersSheet = playersSheet
        var labels = [String]()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let dialogs = WindowDialogs(parentPresenter: { parent, alert, reply in
            XCTAssertTrue(parent === playersSheet)
            labels = alert.contentView.map { descendants($0).compactMap { $0 as? NSTextField }.map(\.stringValue) } ?? []
            answer.presentations += 1
            reply(answer.value)
        })
        let session = try await playerSession(scenario, dialogs: dialogs)
        let players = session.players
        dialogs.window = host
        session.sheet = .players
        let blocked = await dialogs.response(to: NSAlert())
        XCTAssertEqual(blocked, .cancel)
        let second = try XCTUnwrap(players.profiles.first { $0.id != scenario.player.id })
        players.text = try SNBT.encode(scenario.updated)
        try await players.acceptInventoryInput(for: scenario.player.id)
        await players.choose(second.id)
        players.text = players.text.replacingOccurrences(of: "42L", with: "43L")
        let secondDraft = players.text
        try await players.acceptInventoryInput(for: second.id)
        await session.reloadPlayers()
        XCTAssertEqual(players.dirtyCount, 2)
        XCTAssertEqual(players.text, secondDraft)
        XCTAssertEqual(answer.presentations, 0)
        await session.revertPlayerChanges()
        XCTAssertEqual(answer.presentations, 1)
        XCTAssertEqual(players.dirtyCount, 2)
        answer.value = .alertFirstButtonReturn
        await session.revertPlayerChanges()
        XCTAssertEqual(answer.presentations, 2)
        XCTAssertFalse(players.hasUnsavedChanges)
        let restored = players.text
        players.text = restored + " "
        answer.value = .alertSecondButtonReturn
        await session.revertPlayerChanges()
        XCTAssertEqual(answer.presentations, 3)
        XCTAssertTrue(labels.contains("Revert changes for “Bea”?"), labels.joined(separator: "\n"))
        XCTAssertEqual(players.text, restored + " ")
        XCTAssertEqual(session.sheet, .players)
        XCTAssertTrue(host.attachedSheet === playersSheet)
        XCTAssertFalse(host.isVisible)
        XCTAssertFalse(playersSheet.isVisible)
        answer.value = .alertFirstButtonReturn
        await session.revertPlayerChanges()
        XCTAssertEqual(answer.presentations, 4)
        XCTAssertEqual(players.text, restored)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    func testHistoryChecksPlayerDraftBeforeUndoingALaterBlock() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = try await playerSession(scenario)
        let editing = try XCTUnwrap(session.editing)
        try await movePlayer(session, by: 1)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.replacePreview(
            .edit(RegionEdit(selection: BlockSelection(point, point), state: .air), label: "Later block edit"), accepting: editing.previewDataInput)
        editing.apply()
        await editing.waitForAction()
        session.players.text = session.players.text.replacingOccurrences(of: "42L", with: "43L")
        let draft = session.players.text
        let revision = editing.documentRevision
        editing.restoreHistory(to: 0)
        await editing.waitForAction()
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(session.players.text, draft)
        XCTAssertEqual(editing.statusModel.history.cursor, 2)
        XCTAssertTrue(editing.statusModel.message.contains("player data changed"))
        await session.savePlayerData()
        XCTAssertFalse(session.players.hasUnsavedChanges)
        let savedHistory = editing.statusModel.history
        await session.reloadPlayers()
        XCTAssertEqual(editing.statusModel.history, savedHistory)
        try scenario.original.write(to: scenario.file)
        await session.reloadPlayers()
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.canUndo)
        XCTAssertEqual(try SNBT.decode(session.players.text), scenario.player.player)
        await session.shutdown()
    }

    func testDiscardReloadKeepsAppliedChangesWhoseProfileCannotBeRead() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.reload()
        players.text = try SNBT.encode(scenario.updated)
        try await players.acceptInventoryInput(for: scenario.player.id)
        let draft = players.text
        try Data([0]).write(to: scenario.file)
        let changed = await players.refreshCatalog(revertingChanges: true)
        XCTAssertEqual(changed, Set<String>())
        XCTAssertEqual(players.text, draft)
        XCTAssertTrue(players.hasUnsavedChanges)
        XCTAssertEqual(players.readIssues.count, 1)
        XCTAssertTrue(players.status.contains("documents kept"))
    }

    func testQueuedUndoCanBeCancelledWithoutChangingPlayerOrHistory() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = try await playerSession(scenario)
        let editing = try XCTUnwrap(session.editing)
        try await movePlayer(session, by: 1)
        let draft = session.players.text
        editing.undo()
        editing.cancel()
        await editing.waitForAction()
        XCTAssertEqual(session.players.text, draft)
        XCTAssertEqual(editing.statusModel.history.cursor, 1)
        XCTAssertTrue(EditorCommand.undo.enabled(in: session))
        await session.shutdown()
    }
}
