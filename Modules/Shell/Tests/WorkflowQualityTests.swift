import Combine
import Concurrency
import DataEditing
import DataUI
import Document
import Editing
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class WorkflowQualityTests: XCTestCase {
    private var stack: NBT {
        .compound([
            "Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(7), "Custom": .long(9_007_199_254_740_999), "Empty": .list(type: 10, []),
        ])
    }

    func testApplyChoiceSurvivesToolChangesAndCannotChangeDuringAStroke() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        for immediate in [false, true] {
            editing.setApplyImmediately(immediate)
            editing.choosePointerTool(.paint)
            XCTAssertEqual(editing.brushModel.applyImmediately, immediate)
            editing.choosePointerTool(.terrain)
            for operation in TerrainOperation.allCases {
                editing.brushModel.terrainOperation = operation
                XCTAssertEqual(editing.brushModel.applyImmediately, immediate)
            }
        }
        editing.choosePointerTool(.paint)
        editing.brushModel.brushRadius = 0
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.setApplyImmediately(false)
        editing.beginStroke(fixture.ray(8.5))
        XCTAssertFalse(editing.canChangeApplyMode)
        editing.setApplyImmediately(true)
        XCTAssertFalse(editing.brushModel.applyImmediately)
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        editing.cancel()
        editing.setApplyImmediately(true)
        editing.beginStroke(fixture.ray(8.5))
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        editing.undo()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(8, 0, 2).name, "minecraft:stone")
        await fixture.session.shutdown()
    }

    func testInventoryInputSurvivesNavigationAndExplicitPreviewStillWaitsForApply() async throws {
        let scenario = try QualityInventoryNavigation()
        defer { scenario.fixture.remove() }
        try await scenario.enterInput()
        try await scenario.reviewAndPreview()
        try await scenario.apply()
        try await scenario.undo()
        await scenario.session.shutdown()
    }

    func testEnteredPlacementCoordinatesPinPreviewBeforeApplyAndImmediatePlacement() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(false)
        editing.retainClipboard(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:glass", properties: [:])], indices: [0], objects: []))
        editing.paste()
        editing.trackPlacement(fixture.ray(8.5))
        await editing.placement.waitForTracking()
        editing.setPlacementCoordinate(.x, to: 11)
        let pinned = editing.preview?.placement?.origin
        XCTAssertEqual(pinned?.x, 11)
        XCTAssertFalse(editing.placement.followsCursor)
        editing.trackPlacement(fixture.ray(14.5))
        await editing.placement.waitForTracking()
        XCTAssertEqual(editing.preview?.placement?.origin, pinned)
        editing.confirmPlacement()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        editing.setApplyImmediately(true)
        XCTAssertFalse(editing.brushModel.applyImmediately)
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        editing.cancel()
        XCTAssertNil(editing.preview)
        editing.setApplyImmediately(true)
        XCTAssertTrue(editing.brushModel.applyImmediately)
        editing.paste()
        editing.trackPlacement(fixture.ray(11.5))
        await editing.placement.waitForTracking()
        editing.confirmPlacement()
        await editing.placement.waitForTracking()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(11, 1, 2).name, "minecraft:glass")
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        await fixture.session.shutdown()
    }

    func testHiddenInventoryOwnerInputsAreAcceptedTogetherWithoutLosingCustomFields() async throws {
        let inputs = InventoryInputSession()
        let nested = NBT.compound(["Items": .list(type: 10, [stack])])
        var text = try SNBT.encode(.compound(["Items": .list(type: 10, [stack]), "Nested": nested]))
        let first = inputs.editor(key: "Items", path: [], dataVersion: 3955)
        let second = inputs.editor(key: "Items", path: [.key("Nested")], dataVersion: 3955)
        first.choose(0, entries: [0: stack])
        second.choose(0, entries: [0: stack])
        first.countText = "5"
        second.countText = "11"
        XCTAssertTrue(inputs.editor(key: "Items", path: [], dataVersion: 3955) === first)
        XCTAssertEqual(inputs.snapshot.count, 2)
        try await inputs.acceptAll(current: { text }, accept: { text = $0 })
        let root = try SNBT.decode(text)
        XCTAssertEqual(root["Items"]?.items.first?["count"], .int(5))
        XCTAssertEqual(root["Nested"]?["Items"]?.items.first?["count"], .int(11))
        XCTAssertEqual(root["Nested"]?["Items"]?.items.first?["Custom"], stack["Custom"])
        XCTAssertFalse(inputs.hasChanges)
    }

    func testInvalidInputIsCountedAsADraftAndCannotBeDiscardedByAnOldConfirmation() async throws {
        let drafts = NBTEditInput()
        let target = NBTEditInput.Target.block(.zero)
        let text = try SNBT.encode(.compound(["Items": .list(type: 10, [stack])]))
        let draft = drafts.install(target, revision: 0, text: text, reload: false)
        let editor = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(0, entries: [0: stack])
        editor.countText = "bad"
        let snapshot = try XCTUnwrap(drafts.pending.first)
        XCTAssertEqual(drafts.dirtyCount, 1)
        var current = text
        do {
            try await draft.inventory.acceptAll(current: { current }, accept: { current = $0 })
            XCTFail("Invalid input must stop acceptance")
        } catch { XCTAssertTrue(error.localizedDescription.contains("whole number")) }
        XCTAssertEqual(current, text)
        XCTAssertEqual(editor.countText, "bad")
        editor.countText = "9"
        XCTAssertFalse(drafts.discard(snapshot))
        XCTAssertTrue(drafts.discard(try XCTUnwrap(drafts.pending.first)))
        XCTAssertFalse(drafts.isDirty)
        XCTAssertEqual(drafts.blockText, text)
    }

    func testInventoryInputRequiresResolvingAnIndependentlyChangedRawCount() async throws {
        let inputs = InventoryInputSession()
        let editor = inputs.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(0, entries: [0: stack])
        editor.countText = "11"
        let original = NBT.compound(["Items": .list(type: 10, [stack])])
        var text = try SNBT.encode(InventoryEditing.update(original, slot: 0, item: "minecraft:diamond", count: 9, dataVersion: 3955))
        let raw = text
        do {
            try await inputs.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("Conflicting Count must be reviewed")
        } catch { XCTAssertTrue(error.localizedDescription.contains("also changed in NBT")) }
        XCTAssertEqual(text, raw)
        XCTAssertEqual(editor.countText, "11")
        editor.countText = "9"
        try await inputs.acceptAll(current: { text }, accept: { text = $0 })
        XCTAssertFalse(inputs.hasChanges)
        XCTAssertEqual(try SNBT.decode(text)["Items"]?.items.first?["count"], .int(9))
    }

    func testEditItemCopyAcceptsTheCurrentInputAndPreservesTypedCustomData() async throws {
        let original = NBT.compound(["Items": .list(type: 10, [stack])])
        var text = try SNBT.encode(original)
        var copy: InventoryItemCopy?
        let editor = InventorySlotSession(worker: WorkPool(name: "Copy input", count: 1))
        editor.choose(0, entries: [0: stack])
        editor.countText = "11"
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3955, baseline: { original }, current: { text }, updateSource: { text = $0 },
            accept: {
                copy = $0
                return true
            })
        await editor.waitUntilIdle()
        let value = try XCTUnwrap(copy).template.clipboard().entities?.first?["Item"]
        XCTAssertEqual(value?["count"], .int(11))
        XCTAssertEqual(value?["Custom"], stack["Custom"])
        XCTAssertEqual(value?["Empty"], .list(type: 10, []))
        XCTAssertNil(value?["Slot"])
        XCTAssertEqual(try SNBT.decode(text)["Items"]?.items.first?["count"], .int(11))
        XCTAssertFalse(editor.hasInputChanges)
    }

    func testLateCopyDoesNotAcceptNewerInputOrChangeTheSourceDraft() async throws {
        let original = try SNBT.encode(.compound(["Items": .list(type: 10, [stack])]))
        var text = original
        var accepted = false
        let worker = WorkPool(name: "Held copy input", count: 1)
        let editor = InventorySlotSession(worker: worker)
        editor.choose(0, entries: [0: stack])
        editor.countText = "11"
        let began = expectation(description: "Copy input worker held")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let holding = Task {
            try await worker.run {
                began.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [began], timeout: 5)
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3955, current: { text }, updateSource: { text = $0 },
            accept: { _ in
                accepted = true
                return true
            })
        editor.countText = "12"
        gate.signal()
        _ = try await holding.value
        await editor.waitUntilIdle()
        XCTAssertFalse(accepted)
        XCTAssertEqual(text, original)
        XCTAssertEqual(editor.countText, "12")
    }

    func testPlaceAcceptsPendingTemplateInventoryWithoutASeparateSetSlot() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:chest", kind: .block, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        draft.value.text = try SNBT.encode(.compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [stack]), "Custom": .long(99)]))
        let editor = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(0, entries: [0: stack])
        editor.countText = "11"
        individual.place(in: session)
        await individual.waitUntilIdle()
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        let ray = fixture.ray(10.5)
        XCTAssertTrue(editing.beginStructureStroke(ray))
        editing.releaseStructureStroke(ray)
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        let placed = try XCTUnwrap(editing.preview?.placement, editing.statusModel.message).clipboard.objects.first?.data
        XCTAssertEqual(placed?["Items"]?.items.first?["count"], .int(11))
        XCTAssertEqual(placed?["Custom"], .long(99))
        XCTAssertFalse(draft.inventory.hasChanges)
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testProfileChangesCancelLocalInputAndSaveAllWritesOnlyAcceptedData() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let otherFile = scenario.file.deletingLastPathComponent().appendingPathComponent("22345678-1234-1234-1234-123456789abc.dat")
        try scenario.original.write(to: otherFile)
        let players = PlayerSession()
        players.world = scenario.world
        await players.reload()
        await players.choose(scenario.player.id)
        let first = players.inventoryInput(for: scenario.player.id)
        let inventory = first.editor(key: "Inventory", path: [], dataVersion: 3955)
        let ender = first.editor(key: "EnderItems", path: [], dataVersion: 3955)
        let root = try SNBT.decode(players.text)
        inventory.choose(3, entries: [3: root["Inventory"]!.items[0]])
        inventory.countText = "9"
        ender.choose(4, entries: [4: root["EnderItems"]!.items[0]])
        ender.countText = "10"
        try await players.acceptInventoryInput(for: scenario.player.id)
        let other = try XCTUnwrap(players.profiles.first { $0.id != scenario.player.id })
        await players.choose(other.id)
        let second = players.inventoryInput(for: other.id).editor(key: "Inventory", path: [], dataVersion: 3955)
        second.choose(3, entries: [3: root["Inventory"]!.items[0]])
        second.countText = "6"
        XCTAssertEqual(players.dirtyCount, 1)
        await players.reload()
        XCTAssertNil(players.inventoryInputs[scenario.player.id])
        XCTAssertFalse(players.inventoryInput(for: other.id).hasChanges)
        var choices: [String?] = []
        let observation = players.$chosen.sink { choices.append($0) }
        defer { observation.cancel() }
        try await players.saveAll()
        XCTAssertTrue(choices.allSatisfy { $0 == other.id }, "Save all changed the selected player while accepting inventory input")
        XCTAssertFalse(players.hasUnsavedChanges)
        XCTAssertEqual(players.chosen, other.id)
        let records = try PlayerStorage.list(scenario.world)
        let saved = try XCTUnwrap(records.first { $0.id == scenario.player.id })
        XCTAssertEqual(saved.player["Inventory"]?.items.first?["count"], .int(9))
        XCTAssertEqual(saved.player["EnderItems"]?.items.first?["count"], .int(10))
        XCTAssertEqual(saved.player["Inventory"]?.items.first?["components"]?["mod:custom"], .long(123))
        XCTAssertEqual(records.first { $0.id == other.id }?.player["Inventory"]?.items.first?["count"], .int(7))
    }

    func testUnsupportedProfileIsDisclosedAndCannotReachTheWriter() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let source = scenario.player
        let future = PlayerData(
            id: source.id, name: source.name, file: source.file, world: source.world, nested: source.nested, root: source.root, player: source.player,
            digest: source.digest, dataVersion: 4786)
        let writes = QualityWriteCounter()
        let players = PlayerSession(
            load: { _ in FileCatalog(items: [future], issues: []) },
            write: { player, _ in
                await writes.record()
                return player
            })
        players.world = scenario.world
        await players.reload()
        await players.choose(future.id)
        XCTAssertFalse(future.canSave)
        XCTAssertTrue(playerSaveRestriction(for: future)?.contains("4786") == true)
        let saved = await players.save()
        let count = await writes.count
        XCTAssertFalse(saved)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(players.status.contains("Read only"))
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testReopeningTheSameDocumentStartsFreshAndAllowsSaving() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let original = try XCTUnwrap(session.editing)
        let selection = BlockSelection(BlockPosition(x: 2, y: 1, z: 2), BlockPosition(x: 4, y: 2, z: 4))
        original.select(selection)
        _ = try await original.document.fill(BlockSelection(.zero, .zero), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        session.open(fixture.file, preparedMaterials: original.exportMaterials)
        await session.waitForOpening()
        let reopened = try XCTUnwrap(session.editing, session.details)
        XCTAssertFalse(reopened === original)
        XCTAssertTrue(original.retired)
        XCTAssertEqual(reopened.selection, fixture.value.selection(at: .zero))
        let point = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await reopened.document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:diamond_block", properties: [:]), id: UUID())
        try await reopened.saveAccepted()
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(saved.state(point)?.name, "minecraft:diamond_block")
        XCTAssertEqual(reopened.statusModel.history.entries.count, 1)
        await session.shutdown()
    }

    func testFailedAndCancelledOpenKeepTheActiveOperationUntilSuccessfulReplacement() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let maps = session.maps
        let renderer = session.renderer
        let title = session.title
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        session.openDataEditor()
        await editing.waitForAction()
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "99L", with: "101L")
        let context = session.dataEditor?.id
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        await editing.refreshStatus()
        session.open(fixture.root.appendingPathComponent("missing.nbt"), preparedMaterials: editing.exportMaterials)
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        XCTAssertTrue(session.renderer === renderer)
        XCTAssertTrue(session.maps === maps)
        XCTAssertEqual(session.title, title)
        XCTAssertEqual(session.dataEditor?.id, context)
        XCTAssertFalse(editing.retired)
        XCTAssertTrue(editing.hasUnsavedChanges)
        let next = fixture.root.appendingPathComponent("Other.nbt")
        try StructureFormat.write(fixture.value, to: next)
        session.open(next, preparedMaterials: editing.exportMaterials)
        session.cancelOpening()
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        XCTAssertTrue(session.maps === maps)
        XCTAssertEqual(session.title, title)
        XCTAssertEqual(editing.objectModel.dataInput.dirtyCount, 1)
        session.open(next, preparedMaterials: editing.exportMaterials)
        await session.waitForOpening()
        XCTAssertFalse(session.editing === editing)
        XCTAssertFalse(session.maps === maps)
        XCTAssertFalse(session.renderer === renderer)
        XCTAssertTrue(editing.retired)
        XCTAssertTrue(session.title.contains("Other.nbt"))
        session.open(fixture.file, preparedMaterials: session.editing?.exportMaterials)
        await session.waitForOpening()
        let restored = try XCTUnwrap(session.editing, session.details)
        XCTAssertFalse(restored.statusModel.isDirty)
        XCTAssertFalse(restored.statusModel.canUndo)
        let column = try await restored.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(0, 0, 0).name, "minecraft:stone")
        await session.shutdown()
    }
}

private actor QualityWriteCounter {
    private(set) var count = 0
    func record() { count += 1 }
}

@MainActor private final class QualityInventoryNavigation {
    let fixture: EditorFeedbackFixture
    var session: DocumentSession { fixture.session }
    private let point = BlockPosition(x: 5, y: 1, z: 5)
    private var editing: EditingSession!
    private var draft: NBTEditInput.Value!
    private var pending: NBTEditInput.Snapshot!
    private var slot: InventorySlotSession!

    init() throws { fixture = try EditorFeedbackFixture() }

    func enterInput() async throws {
        await fixture.open()
        editing = try XCTUnwrap(session.editing)
        editing.choose(point, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        draft = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        slot = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        slot.choose(0, entries: [:])
        slot.item = "minecraft:diamond"
        slot.countText = "9"
        XCTAssertFalse(editing.hasUnsavedChanges)
        pending = try XCTUnwrap(editing.objectModel.dataInput.pending.first)
    }

    func reviewAndPreview() async throws {
        editing.choose(.zero, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        XCTAssertNil(editing.objectModel.dataInput.current(.block(point)))
        editing.choose(point, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        draft = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        slot = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        slot.choose(0, entries: [:])
        slot.item = "minecraft:diamond"
        slot.countText = "9"
        editing.setApplyImmediately(true)
        editing.proposeNBT(immediately: false)
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        XCTAssertFalse(draft.inventory.hasChanges)
    }

    func apply() async throws {
        editing.apply()
        await editing.waitForAction()
        verifyApplied(try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point))))
    }

    private func verifyApplied(_ saved: CapturedSelection) {
        XCTAssertEqual(saved.value.objects.first?.data["Items"]?.items.first?["count"], .int(9))
        XCTAssertEqual(saved.value.objects.first?.data["CustomChest"], .long(99))
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
    }

    func undo() async throws {
        editing.undo()
        await editing.waitForAction()
        verifyUndone(try await editing.document.column(point.column))
    }

    private func verifyUndone(_ restored: ChunkColumn?) {
        XCTAssertEqual(restored?.blockEntities, fixture.value.objects)
    }
}
