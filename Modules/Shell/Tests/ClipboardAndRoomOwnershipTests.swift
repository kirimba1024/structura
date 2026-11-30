import Analysis
import Concurrency
import Document
import Editing
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ClipboardAndRoomOwnershipTests: XCTestCase {
    private func value(_ name: String, version: Int = 3955) -> BlockClipboard {
        BlockClipboard(
            dataVersion: version, size: SIMD3(3, 1, 2), palette: [.init(name: name, properties: [:])],
            indices: Array(repeating: 0, count: 6), objects: [])
    }

    private func externalEntity() -> NBT {
        .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([9, 8, 7, 6]), "Foreign": .longs([1, UInt64.max]),
            "Pos": .list(type: 6, [.double(40.25), .double(1), .double(2.5)]),
        ])
    }

    private func copy(_ area: BlockSelection, in session: DocumentSession) async throws -> BlockClipboard {
        let editing = try XCTUnwrap(session.editing)
        editing.select(area)
        session.copySelection()
        await editing.waitForAction()
        return try XCTUnwrap(editing.clipboard)
    }

    private func copyInAnotherDocument(_ session: DocumentSession) async throws -> BlockClipboard {
        session.choosePointerTool(.select)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copied = try await copy(.init(.zero, .zero), in: child)
        XCTAssertTrue(session.workshop.returnToDocument() === session)
        return copied
    }

    func testClipboardExportUsesTheOtherDocumentsCopyAndKeepsThePaintContent() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let paint = try await copy(.init(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 3, z: 6)), in: session)
        session.pasteClipboard()
        editing.placement.spacing = 9
        let options = editing.placement.options
        let copied = try await copyInAnotherDocument(session)
        XCTAssertNotEqual(editing.clipboard?.size, copied.size)
        XCTAssertEqual(session.availableClipboard?.size, copied.size)
        let output = fixture.root.appendingPathComponent("clipboard.nbt")
        session.exportClipboard(to: output)
        await editing.settleCurrentAction()
        let exported = try StructureFormat.read(output)
        XCTAssertTrue(exported.hasSameBlocks(as: copied))
        XCTAssertEqual(exported.objects, copied.objects)
        XCTAssertEqual(exported.entities, copied.entities)
        XCTAssertTrue(try XCTUnwrap(editing.paintClipboard).hasSameBlocks(as: paint))
        XCTAssertEqual(editing.placement.spacing, 9)
        XCTAssertEqual(editing.placement.options, options)
        session.pasteClipboard()
        XCTAssertTrue(try XCTUnwrap(editing.paintClipboard).hasSameBlocks(as: copied))
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testClipboardUpgradeUsesTheOtherDocumentsCopyInsteadOfTheOldCopyWithNBT() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = fixture.value
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: 3953, size: original.size, palette: original.palette, indices: original.indices,
                objects: original.objects, entities: original.entities), to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let paint = try await copy(.init(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 3, z: 6)), in: session)
        XCTAssertNotNil(JavaTranslation.upgradeRestriction(paint))
        session.pasteClipboard()
        let copied = try await copyInAnotherDocument(session)
        XCTAssertNil(JavaTranslation.upgradeRestriction(copied))
        session.upgradeClipboard()
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.clipboard?.dataVersion, 3955, editing.statusModel.fileMessage)
        XCTAssertEqual(editing.clipboard?.size, copied.size)
        XCTAssertEqual(session.application.clipboard?.value.dataVersion, 3955)
        XCTAssertEqual(editing.paintClipboard?.dataVersion, paint.dataVersion)
        XCTAssertEqual(editing.paintClipboard?.objects, paint.objects)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testLateUpgradeKeepsANewerSharedCopyWithoutChangingTheLocalCopy() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let old = value("minecraft:stone", version: 3953)
        session.application.clipboard = ClipboardSnapshot(value: old, anchor: .zero)
        session.adoptClipboard()
        let began = expectation(description: "Clipboard upgrade queued")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let blocker = Task {
            try await editing.files.run {
                began.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [began], timeout: 5)
        session.upgradeClipboard()
        _ = session.application.beginClipboardCopy()
        let newer = ClipboardSnapshot(value: value("minecraft:gold_block"), anchor: .init(x: 1, y: 0, z: 0))
        session.application.clipboard = newer
        gate.signal()
        try await blocker.value
        await editing.settleCurrentAction()
        XCTAssertEqual(session.application.clipboard?.id, newer.id)
        XCTAssertEqual(editing.clipboard?.dataVersion, 3953)
        XCTAssertTrue(try XCTUnwrap(editing.clipboard).hasSameBlocks(as: old))
        XCTAssertTrue(try XCTUnwrap(session.availableClipboard).hasSameBlocks(as: newer.value))
        await session.shutdown()
    }

    func testSharedCopyChangedDuringExportChoiceKeepsTheDestinationUntouched() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let application = fixture.session.application
        application.clipboard = ClipboardSnapshot(value: value("minecraft:stone"), anchor: .zero)
        let source = application.clipboard?.id
        let began = expectation(description: "Export file choice")
        let choice = ClipboardExportChoice(began)
        let editing = EditingSession(
            document: WorldDocument(world: fixture.root) { _ in nil }, chooseFile: { _ in await choice.file() }
        ) { _ in }
        editing.retainClipboard(try XCTUnwrap(application.clipboard?.value))
        let output = fixture.root.appendingPathComponent("existing.nbt")
        let marker = Data("Existing destination".utf8)
        try marker.write(to: output)
        editing.exportStructure(accepting: { application.clipboard?.id == source })
        await fulfillment(of: [began], timeout: 5)
        application.clipboard = ClipboardSnapshot(value: value("minecraft:gold_block"), anchor: .zero)
        choice.finish(output)
        await editing.settleCurrentAction()
        XCTAssertEqual(try Data(contentsOf: output), marker)
        XCTAssertTrue(editing.statusModel.fileMessage.contains("source changed"))
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await editing.finish()
        await fixture.session.shutdown()
    }

    func testPasteTransfersAcceptedAxesAndOriginalPositionUsesItsOwnDefaultSpacing() async throws {
        for stamping in [false, true] {
            let editing = EditingSession(document: WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in nil }) { _ in }
            let copied = value("minecraft:stone")
            editing.retainClipboard(copied, origin: .zero)
            try editing.placeCopy(value("minecraft:gold_block"), blocks: true, creatures: false, stamping: true)
            editing.transformAxis = .x
            editing.mirrorAxis = .z
            editing.placement.spacing = 9
            var input = editing.pasteOptionsInput(for: .clipboard)
            input.rotationAxis = .z
            input.mirrorAxis = .y
            input.spacing = 7
            try editing.preparePasteOptions(input, target: editing.pasteOptionsTarget(for: .clipboard))
            await editing.waitForAction()
            XCTAssertEqual(editing.transformAxis, .x)
            XCTAssertEqual(editing.mirrorAxis, .z)
            XCTAssertEqual(editing.placement.spacing, 9)
            editing.paste(stamping: stamping)
            XCTAssertEqual(editing.transformAxis, .z)
            XCTAssertEqual(editing.mirrorAxis, .y)
            XCTAssertEqual(editing.placement.spacing, 7)
            editing.cancel()
            editing.retainClipboard(copied, origin: .zero)
            editing.placement.spacing = 9
            editing.pasteAtOriginalPosition()
            XCTAssertEqual(editing.placement.spacing, 3)
            XCTAssertEqual(editing.transformAxis, .y)
            XCTAssertEqual(editing.mirrorAxis, .x)
            XCTAssertEqual(editing.preview?.placement?.origin, .zero)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            await editing.finish()
        }
    }

    func testWholeRoomViewsIncludeExternalEntitiesAcrossAcceptedEditsAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = fixture.value
        let entity = externalEntity()
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: original.dataVersion, size: original.size, palette: original.palette, indices: original.indices,
                objects: original.objects, entities: [entity]), to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let parent = fixture.session
        try await parent.workshop.openForEditing(fixture.file)
        let child = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        let selected = try await editing.document.readSelection(bounds)
        XCTAssertTrue(selected.entities?.isEmpty != false)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertNil(projections.failure, projections.status)
        XCTAssertEqual(projections.composition?.entities, 1)
        XCTAssertEqual(projections.images.count, 6)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(projections.sheet?.views.first?.geometry.bounds.upper.x), 40)
        let pixels = try XCTUnwrap(projections.sheet).views.map(\.pixels)
        let column = try await editing.document.column(.init(x: 2, z: 0))
        let target = try XCTUnwrap(column?.entities.first)
        editing.setApplyImmediately(false)
        try await editing.selectEntities([target])
        editing.deleteSelection()
        await editing.previewWork.wait()
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertTrue(editing.previewFailure?.contains("beyond this structure") == true, editing.previewDetail)
        editing.cancel()
        let point = BlockPosition(x: 10, y: 1, z: 1)
        editing.select(.init(point, point))
        editing.submit(.edit(RegionEdit(selection: .init(point, point), state: try BlockCatalog.resolve("gold_block")), label: "Paint"), immediately: false)
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        await editing.waitForAction()
        await projections.waitUntilIdle()
        XCTAssertEqual(editing.documentBounds, bounds)
        XCTAssertEqual(projections.composition?.entities, 1)
        XCTAssertNotEqual(projections.sheet?.views.map(\.pixels), pixels)
        editing.undo()
        await editing.waitForAction()
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.composition?.entities, 1)
        XCTAssertEqual(projections.sheet?.views.map(\.pixels), pixels)
        let saved = try XCTUnwrap(editing.structure).capture(await editing.document.snapshot())
        XCTAssertEqual(saved.entities, [entity])
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertTrue(parent.editing?.statusModel.history.entries.isEmpty == true)
        await parent.shutdown()
    }

    func testFullCaptureInvalidatesWhenOnlyDataOutsideTheRequestedBoxChanges() async throws {
        let blocks = value("minecraft:stone")
        let source = try StructureSource(
            value: BlockClipboard(
                dataVersion: blocks.dataVersion, size: blocks.size, palette: blocks.palette, indices: blocks.indices,
                objects: [], entities: [externalEntity()]), file: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString))
        let document = WorldDocument(world: source.file) { address in
            DocumentSource(column: source.columns[address] ?? DocumentSource.vacant(address, version: 3955).column, digest: Data([1]))
        }
        let pool = WorkPool(name: "Full projection source", count: 1)
        let projections = ProjectionSession(
            document: document, scope: .structure,
            capture: { request in
                let snapshot = await document.snapshot()
                let value = try await pool.run { try source.capture(snapshot) }
                return CapturedSelection(revision: snapshot.revision, value: value, dependencies: snapshot.dependencies(in: request.dependencyBounds))
            })
        projections.materials = try await Task.detached { try TestResources.materials() }.value
        projections.update(.init(selection: source.bounds))
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.composition?.entities, 1, projections.status)
        let before = await document.snapshot()
        let column = try await document.column(.init(x: 2, z: 0))
        let target = try XCTUnwrap(column?.entities.first)
        let selected = try await document.captureEntities([target])
        let plan = EntityGroupEdit(before: selected, after: nil)
        _ = try await document.edit(plan.edits(), label: "Delete entity", id: UUID())
        let changed = await document.snapshot()
        XCTAssertEqual(before.dependencies(in: source.bounds), changed.dependencies(in: source.bounds))
        XCTAssertNotEqual(before.revision, changed.revision)
        projections.documentChanged(changed)
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.requestedBounds, source.bounds)
        XCTAssertEqual(projections.composition?.entities, 0, projections.status)
        _ = try await document.undo(id: UUID())
        projections.documentChanged(await document.snapshot())
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.composition?.entities, 1, projections.status)
        projections.cancel()
    }
}

@MainActor private final class ClipboardExportChoice {
    private let began: XCTestExpectation
    private var continuation: CheckedContinuation<URL?, Never>?

    init(_ began: XCTestExpectation) { self.began = began }

    func file() async -> URL? {
        await withCheckedContinuation {
            continuation = $0
            began.fulfill()
        }
    }

    func finish(_ file: URL) {
        continuation?.resume(returning: file)
        continuation = nil
    }
}
