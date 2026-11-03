import DataEditing
import Document
import Editing
import Formats
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateDataCopyTests: XCTestCase {
    func testUnappliedChestFieldsAndInventoryBecomeAnIndependentSelectedCopy() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let source = fixture.value
        let object = source.objects[0]
        guard case .compound(var fields) = object.data else { return XCTFail("Block data compound") }
        fields["mod:empty"] = .list(type: 8, [])
        let data = NBT.compound(fields)
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: source.dataVersion, size: source.size, palette: source.palette, indices: source.indices,
                objects: [BlockEntity(position: object.position, data: data)], entities: source.entities), to: fixture.file)
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let point = object.position
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        root.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        let context = try XCTUnwrap(root.activeDataContext)
        let original = try SNBT.decode(editing.objectModel.objectNBT)
        let changed = try InventoryEditing.update(original, slot: 0, item: "minecraft:diamond", count: 1, dataVersion: source.dataVersion)
        editing.objectModel.objectNBT = try SNBT.encode(changed)
        let draft = try XCTUnwrap(editing.isolationCopyDraft)
        let slot = draft.inventory.editor(key: "Items", path: [], dataVersion: source.dataVersion)
        slot.choose(0, entries: [0: try XCTUnwrap(changed["Items"]?.items.first)])
        slot.countText = "7"
        let revision = editing.documentRevision
        let history = editing.statusModel.history
        let camera = root.cameraPresentation
        let request = editing.selectionRequest
        let bytes = try Data(contentsOf: fixture.file)
        XCTAssertNil(root.isolateSelectionUnavailable)
        let button = SelectionCopyToIsolateButton(session: root)
        XCTAssertNil(button.disabledReason)
        button.perform()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(room.editing)
        let value = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(value.objects.first?.data["Items"]?.items.first?["count"], .int(7))
        XCTAssertEqual(value.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(value.objects.first?.data["mod:empty"], .list(type: 8, []))
        XCTAssertEqual(copy.selection, copy.documentBounds)
        XCTAssertTrue(copy.statusModel.history.entries.isEmpty)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertTrue(editing.objectModel.drafts.isDirty)
        let sourceBlock = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(sourceBlock.objects.first?.data["Items"]?.items, [])
        room.showWorld()
        XCTAssertTrue(root.showsScene)
        XCTAssertEqual(root.cameraPresentation, camera)
        XCTAssertEqual(editing.selectionRequest, request)
        root.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        XCTAssertEqual(root.activeDataContext?.target, context.target)
        XCTAssertEqual(editing.isolationCopyDraft?.id, draft.id)
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["Items"]?.items.first?["count"], .int(7))
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testLateSourceInputRejectsTheOldCopyAndRetryIncludesTheLatestValue() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        root.openDataEditor()
        await editing.waitForDataChange()
        let before = editing.objectModel.objectNBT
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Copy validation held")
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        root.isolateSelection()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while editing.files.outstanding < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThanOrEqual(editing.files.outstanding, 2)
        let latest = try SNBT.encode(InventoryEditing.update(SNBT.decode(before), slot: 0, item: "minecraft:diamond", count: 9, dataVersion: 3955))
        editing.objectModel.objectNBT = latest
        gate.signal()
        _ = try await holding.value
        await root.workshop.waitUntilReady()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.issues.issues.contains { $0.text.contains("source data changed") })
        XCTAssertEqual(editing.objectModel.objectNBT, latest)
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let copy = try XCTUnwrap(root.workshop.activeEditor?.editing)
        let value = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(value.objects.first?.data["Items"]?.items.first?["count"], .int(9))
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await root.shutdown()
    }

    func testCurrentEntityDataPreviewCopiesWithoutApplyingAndRemovalHasAnExplicitRefusal() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        root.openDataEditor()
        await editing.waitForDataChange()
        let value = try NBTPath(components: [.key("Entities"), .index(0), .key("CustomCow")]).replacing(
            in: SNBT.decode(editing.objectModel.entitiesNBT), with: .long(73))
        editing.objectModel.entitiesNBT = try SNBT.encode(value)
        editing.proposeEntities()
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.canApplyPreview)
        XCTAssertNil(root.isolateSelectionUnavailable)
        let bytes = try Data(contentsOf: fixture.file)
        let revision = editing.documentRevision
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(room.editing)
        XCTAssertEqual(copy.selectedEntity?.data["CustomCow"], .long(73))
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.objectModel.drafts.isDirty)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        room.showWorld()
        editing.cancel()
        await editing.waitForDataChange()
        editing.proposeEntities(remove: true)
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        XCTAssertTrue(root.isolateSelectionUnavailable?.contains("removal") == true)
        XCTAssertNil(root.isolateWorkspaceUnavailable)
        root.isolateSelection()
        XCTAssertNil(root.workshop.activeEditor)
        root.showIsolate()
        await root.workshop.waitUntilReady()
        XCTAssertTrue(root.workshop.activeEditor === room)
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testCancellingRoomReplacementKeepsBothTheRoomAndTheSourceDraft() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(room.editing)
        let point = BlockPosition.zero
        copy.perform { document, id in try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await copy.waitForAction()
        let roomRevision = copy.documentRevision
        let history = copy.statusModel.history
        room.showWorld()
        source.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await source.waitForSelection()
        root.openDataEditor()
        await source.waitForDataChange()
        source.objectModel.objectNBT = try SNBT.encode(
            InventoryEditing.update(SNBT.decode(source.objectModel.objectNBT), slot: 0, item: "minecraft:diamond", count: 3, dataVersion: 3955))
        let draft = source.objectModel.objectNBT
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.applicationRoot.isolatedDocument === room)
        XCTAssertEqual(copy.documentRevision, roomRevision)
        XCTAssertEqual(copy.statusModel.history, history)
        XCTAssertEqual(source.objectModel.objectNBT, draft)
        XCTAssertTrue(source.objectModel.drafts.isDirty)
        XCTAssertTrue(source.statusModel.history.entries.isEmpty)
        await root.shutdown()
    }

    func testStaleDataAndUnrelatedMovePreviewsAreKeptAndExplainWhyCopyMustWait() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        root.openDataEditor()
        await editing.waitForDataChange()
        let original = try SNBT.decode(editing.objectModel.objectNBT)
        editing.objectModel.objectNBT = try SNBT.encode(InventoryEditing.update(original, slot: 0, item: "minecraft:diamond", count: 2, dataVersion: 3955))
        editing.proposeNBT()
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        XCTAssertNil(root.isolateSelectionUnavailable)
        let button = SelectionCopyToIsolateButton(session: root)
        XCTAssertNil(button.disabledReason)
        editing.objectModel.objectNBT = try SNBT.encode(InventoryEditing.update(original, slot: 0, item: "minecraft:diamond", count: 3, dataVersion: 3955))
        XCTAssertNotNil(root.isolateSelectionUnavailable)
        XCTAssertNotNil(button.disabledReason)
        button.perform()
        XCTAssertFalse(root.workshop.capturingIsolation)
        XCTAssertNotNil(editing.preview)
        editing.cancel()
        await editing.waitForDataChange()
        root.copySelection(.move)
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        XCTAssertNil(editing.pendingNBTDraft)
        XCTAssertNotNil(root.isolateSelectionUnavailable)
        root.isolateSelection()
        XCTAssertFalse(root.workshop.capturingIsolation)
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await root.shutdown()
    }
}
