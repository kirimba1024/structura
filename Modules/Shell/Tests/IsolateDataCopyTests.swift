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
        try await prepareChestDraft(fixture)
        try await checkUnappliedChestCopy(ChestCopyCapture(fixture))
        await fixture.session.shutdown()
    }

    private func prepareChestDraft(_ fixture: EditorFeedbackFixture) async throws {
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
        let original = try SNBT.decode(editing.objectModel.objectNBT)
        let changed = try InventoryEditing.update(original, slot: 0, item: "minecraft:diamond", count: 1, dataVersion: source.dataVersion)
        editing.objectModel.objectNBT = try SNBT.encode(changed)
        let draft = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        let slot = draft.inventory.editor(key: "Items", path: [], dataVersion: source.dataVersion)
        slot.choose(0, entries: [0: try XCTUnwrap(changed["Items"]?.items.first)])
        slot.countText = "7"
    }

    private func checkUnappliedChestCopy(_ captured: ChestCopyCapture) async throws {
        let root = captured.root
        let editing = captured.editing
        let point = captured.fixture.value.objects[0].position
        XCTAssertNil(root.isolateSelectionUnavailable)
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(room.editing)
        let value = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(value.objects.first?.data["Items"]?.items.first?["count"], .int(7))
        XCTAssertEqual(value.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(value.objects.first?.data["mod:empty"], .list(type: 8, []))
        XCTAssertEqual(copy.selection, BlockSelection(.zero, .zero))
        XCTAssertEqual(copy.documentBounds?.dimensions, SIMD3(repeating: 8))
        let acceptedHistory = await copy.document.history()
        XCTAssertTrue(acceptedHistory.entries.isEmpty)
        XCTAssertEqual(editing.documentRevision, captured.revision)
        XCTAssertEqual(editing.statusModel.history, captured.history)
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        let sourceBlock = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(sourceBlock.objects.first?.data["Items"]?.items, [])
        room.showWorld()
        XCTAssertTrue(root.showsScene)
        XCTAssertEqual(root.cameraPresentation, captured.camera)
        XCTAssertEqual(editing.selectionRequest, captured.request)
        root.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        XCTAssertEqual(root.activeDataContext?.target, captured.target)
        let reopened = try XCTUnwrap(editing.isolationCopyDraft)
        XCTAssertNotEqual(reopened.id, captured.draftID)
        XCTAssertFalse(reopened.isDirty)
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["Items"]?.items, [])
        XCTAssertEqual(try Data(contentsOf: captured.fixture.file), captured.bytes)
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
        editing.objectModel.objectNBT = try SNBT.encode(
            InventoryEditing.update(SNBT.decode(before), slot: 0, item: "minecraft:diamond", count: 1, dataVersion: 3955))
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
        XCTAssertTrue(root.issues.issues.contains { $0.text.contains("Unable to isolate selection") }, root.issues.issues.map(\.text).joined(separator: "\n"))
        XCTAssertEqual(editing.objectModel.objectNBT, latest)
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let copy = try XCTUnwrap(root.workshop.activeEditor?.editing)
        let value = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(value.objects.first?.data["Items"]?.items.first?["count"], .int(9))
        let acceptedHistory = await editing.document.history()
        XCTAssertTrue(acceptedHistory.entries.isEmpty)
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
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        XCTAssertEqual(editing.documentRevision, revision)
        let acceptedHistory = await editing.document.history()
        XCTAssertTrue(acceptedHistory.entries.isEmpty)
        room.showWorld()
        editing.cancel()
        await editing.waitForDataChange()
        root.openDataEditor(entities: true)
        await editing.waitForDataChange()
        editing.proposeEntities(remove: true)
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview, editing.statusModel.fileMessage)
        XCTAssertTrue(root.isolateSelectionUnavailable?.contains("removal") == true, root.isolateSelectionUnavailable ?? "Expected refusal")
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
        XCTAssertTrue(source.objectModel.dataInput.isDirty)
        let acceptedHistory = await source.document.history()
        XCTAssertTrue(acceptedHistory.entries.isEmpty)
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
        editing.objectModel.objectNBT = try SNBT.encode(InventoryEditing.update(original, slot: 0, item: "minecraft:diamond", count: 3, dataVersion: 3955))
        XCTAssertNotNil(root.isolateSelectionUnavailable)
        root.isolateSelection()
        XCTAssertFalse(root.workshop.capturingIsolation)
        XCTAssertNotNil(editing.preview)
        editing.cancel()
        await editing.waitForDataChange()
        root.closeDataEditor()
        await editing.waitForSelection()
        root.copySelection(.move)
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview?.placement?.source, editing.statusModel.message)
        XCTAssertNil(editing.previewDataInput)
        XCTAssertNotNil(root.isolateSelectionUnavailable)
        root.isolateSelection()
        XCTAssertFalse(root.workshop.capturingIsolation)
        XCTAssertNotNil(editing.preview)
        let acceptedHistory = await editing.document.history()
        XCTAssertTrue(acceptedHistory.entries.isEmpty)
        await root.shutdown()
    }
}

@MainActor private final class ChestCopyCapture {
    let fixture: EditorFeedbackFixture
    let root: DocumentSession
    let editing: EditingSession
    let target: DataEditorContext.Target
    let draftID: UUID
    let revision: UInt64
    let history: DocumentHistory
    let camera: CameraPresentation
    let request: SelectionRequest?
    let bytes: Data

    init(_ fixture: EditorFeedbackFixture) throws {
        self.fixture = fixture
        root = fixture.session
        editing = try XCTUnwrap(root.editing)
        target = try XCTUnwrap(root.activeDataContext).target
        draftID = try XCTUnwrap(editing.isolationCopyDraft).id
        revision = editing.documentRevision
        history = editing.statusModel.history
        camera = root.cameraPresentation
        request = editing.selectionRequest
        bytes = try Data(contentsOf: fixture.file)
    }
}
