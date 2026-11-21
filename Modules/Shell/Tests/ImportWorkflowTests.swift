import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ImportWorkflowTests: XCTestCase {
    private enum Previous { case select, stamp, preview, files }
    private enum Failure { case read, size, filter }
    private let oldCopy = BlockClipboard(
        dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:gold_block", properties: [:])], indices: [0], objects: [])

    private func prepare(_ previous: Previous, in session: DocumentSession) throws -> EditingSession {
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(previous == .stamp || previous == .preview ? .paint : .select)
        editing.select(BlockSelection(.zero, .zero))
        editing.showVirtual(oldCopy, name: "Previous copy", origin: .init(x: 7, y: 1, z: 7))
        if previous == .stamp { editing.paste(stamping: true) }
        if previous == .preview { editing.paste(followCursor: false) }
        if previous == .files { session.openTools(.files) }
        return editing
    }

    func testFailedReadAndUnplaceableImportKeepThePreviousWorkspaceAndContents() async throws {
        let cases: [(Previous, Failure)] = [(.select, .read), (.stamp, .read), (.preview, .read), (.files, .read), (.preview, .size), (.preview, .filter)]
        for (previous, failure) in cases {
            let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
            defer { fixture.remove() }
            let original = try Data(contentsOf: fixture.file)
            let input = failure == .filter ? fixture.file : fixture.root.appendingPathComponent("unavailable.nbt")
            if failure == .size {
                try StructureFormat.write(
                    BlockClipboard(
                        dataVersion: 3955, size: SIMD3(2050, 1, 1), palette: oldCopy.palette, indices: [UInt32](repeating: 0, count: 2050), objects: []),
                    to: input)
            } else if failure == .read {
                try Data("Invalid NBT".utf8).write(to: input)
            }
            await fixture.open()
            let session = fixture.session
            let editing = try prepare(previous, in: session)
            if previous == .select {
                editing.save()
                XCTAssertTrue(editing.fileBusy)
                XCTAssertTrue(session.canPickScene)
                await editing.settleCurrentAction()
            }
            if failure == .filter { editing.pasteOptions.filter = "stone[" }
            let mode = session.editorMode
            let destination = session.destination
            let virtual = editing.virtualStructure?.id
            let preview = editing.preview?.placement?.contentID
            let origin = editing.clipboardOrigin
            let stamping = editing.isStamping
            session.importClipboard(from: input)
            XCTAssertEqual(session.editorMode, mode)
            XCTAssertEqual(session.destination, destination)
            XCTAssertTrue(editing.preparingFile)
            XCTAssertFalse(session.canBrushScene)
            XCTAssertFalse(session.canPickScene)
            XCTAssertFalse(session.canManipulateScene)
            XCTAssertFalse(editing.canPaintStructure)
            await editing.settleCurrentAction()
            XCTAssertEqual(session.editorMode, mode)
            XCTAssertEqual(session.destination, destination)
            XCTAssertEqual(editing.virtualStructure?.id, virtual)
            XCTAssertEqual(editing.preview?.placement?.contentID, preview)
            XCTAssertEqual(editing.clipboard?.palette, oldCopy.palette)
            XCTAssertEqual(editing.clipboardOrigin, origin)
            XCTAssertEqual(editing.isStamping, stamping)
            XCTAssertFalse(editing.fileBusy)
            XCTAssertFalse(editing.statusModel.fileMessage.contains("Imported"))
            XCTAssertFalse(editing.statusModel.fileMessage.contains("Reading structure"))
            XCTAssertFalse(editing.statusModel.fileMessage.isEmpty)
            let status = await editing.document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            await session.shutdown()
        }
    }

    func testCancelChangedInputNewClipboardAndRetirementRejectPendingImport() async throws {
        for change in ["cancel", "input", "clipboard", "retire"] {
            let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
            defer { fixture.remove() }
            let original = try Data(contentsOf: fixture.file)
            await fixture.open()
            let session = fixture.session
            let editing = try prepare(.stamp, in: session)
            let virtual = editing.virtualStructure?.id
            let release = DispatchSemaphore(value: 0)
            let started = expectation(description: "Import worker held")
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [started], timeout: 5)
            session.importClipboard(from: fixture.file)
            let newer = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
            if change == "cancel" {
                editing.cancel()
                await editing.settleCurrentAction()
                XCTAssertFalse(editing.fileBusy)
            }
            if change == "input" { session.releaseInput(preservingPreview: true) }
            if change == "clipboard" { editing.retainClipboard(newer) }
            if change == "retire" { editing.retire() }
            release.signal()
            try await holding.value
            await editing.settleCurrentAction()
            XCTAssertEqual(editing.virtualStructure?.id, virtual)
            XCTAssertEqual(editing.clipboard?.palette, change == "clipboard" ? newer.palette : oldCopy.palette)
            if change == "cancel" || change == "input" { XCTAssertTrue(editing.isStamping) }
            XCTAssertFalse(editing.statusModel.fileMessage.contains("Imported"))
            let status = await editing.document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            await session.shutdown()
        }
    }

    func testImportOffersPreparedContentsAfterFileWorkAndDeclineKeepsPreviousPreview() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        await fixture.open()
        let editing = try prepare(.preview, in: fixture.session)
        let preview = editing.preview?.placement?.contentID
        let virtual = editing.virtualStructure?.id
        var offered = 0
        editing.importStructure(from: fixture.file) { value in
            offered += 1
            XCTAssertFalse(editing.fileBusy)
            XCTAssertEqual(value.objects.first?.data["CustomChest"], .long(99))
            return false
        }
        await editing.settleCurrentAction()
        XCTAssertEqual(offered, 1)
        XCTAssertEqual(editing.virtualStructure?.id, virtual)
        XCTAssertEqual(editing.preview?.placement?.contentID, preview)
        XCTAssertEqual(editing.clipboard?.palette, oldCopy.palette)
        await fixture.session.shutdown()
    }

    func testSuccessfulImportArmsOnlyThePreparedCopyAndPlacesThroughUndoRedoAndSave() async throws {
        for immediate in [false, true] {
            let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
            defer { fixture.remove() }
            let source = try PlacementCleanup.trim(fixture.value).value
            let input = fixture.root.appendingPathComponent("imported.nbt")
            try StructureFormat.write(source, to: input)
            let inputBytes = try Data(contentsOf: input)
            var indices = fixture.value.indices
            for z in 12...16 { for x in 12...16 { indices[x + z * 24] = 1 } }
            try StructureFormat.write(
                BlockClipboard(
                    dataVersion: fixture.value.dataVersion, size: fixture.value.size, palette: fixture.value.palette, indices: indices,
                    objects: fixture.value.objects, entities: fixture.value.entities), to: fixture.file)
            let original = try Data(contentsOf: fixture.file)
            await fixture.open()
            let session = fixture.session
            session.setApplyImmediately(immediate)
            let editing = try prepare(.preview, in: session)
            let options = PasteOptions(includeAir: false, copies: 3, step: SIMD3(2, 0, 0))
            try editing.updatePasteOptions(options)
            _ = editing.placement.setContents(blocks: immediate, creatures: !immediate)
            let oldPreview = editing.preview?.placement?.contentID
            session.importClipboard(from: input)
            XCTAssertEqual(editing.preview?.placement?.contentID, oldPreview)
            XCTAssertFalse(editing.canPaintStructure)
            await editing.settleCurrentAction()
            XCTAssertEqual(session.editorMode, .paint)
            XCTAssertEqual(session.paletteTab, .blocks)
            XCTAssertTrue(editing.isStamping, editing.statusModel.fileMessage)
            XCTAssertTrue(editing.canPaintStructure)
            XCTAssertEqual(editing.brushModel.applyImmediately, immediate)
            XCTAssertNil(editing.preview)
            XCTAssertEqual(editing.pasteOptions, options)
            XCTAssertTrue(editing.placement.blocks)
            XCTAssertTrue(editing.placement.creatures)
            XCTAssertEqual(editing.clipboardAnchor, .init(x: 2, y: 0, z: 2))
            let before = await editing.document.history()
            XCTAssertTrue(before.entries.isEmpty)
            let destination = BlockPosition(x: 12, y: 1, z: 12)
            let ray = BlockRay(origin: SIMD3(14.5, 5, 14.5), direction: SIMD3(0, -1, 0))
            XCTAssertTrue(editing.beginStructureStroke(ray))
            editing.releaseStructureStroke(ray)
            await editing.placement.waitForStamping()
            await editing.waitForAction()
            if !immediate {
                XCTAssertNotNil(editing.preview)
                await editing.previewWork.wait()
                XCTAssertEqual(editing.preview?.placement?.origin, destination)
                XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
                editing.apply()
                await editing.waitForAction()
            }
            let region = source.selection(at: destination)
            let pasted = try await editing.document.readSelection(region)
            let context =
                "Immediate=\(immediate); \(editing.statusModel.message); file=\(editing.statusModel.fileMessage); preview=\(editing.preview?.label ?? "none"); unchanged=\(editing.blockTransform.isUnchanged); cursor=\(editing.placement.pendingCursor != nil)"
            XCTAssertEqual(pasted.objects.first?.data["CustomChest"], .long(99), context)
            XCTAssertEqual(pasted.objects.first?.data["Items"], .list(type: 10, []))
            XCTAssertEqual(pasted.entities?.count, 2)
            let accepted = await editing.document.history()
            XCTAssertEqual(accepted.entries.count, 1)
            XCTAssertEqual(accepted.cursor, 1)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.readSelection(region)
            XCTAssertTrue(undone.objects.isEmpty)
            XCTAssertTrue(undone.entities?.isEmpty ?? true)
            editing.redo()
            await editing.waitForAction()
            editing.save()
            await editing.settleCurrentAction()
            let saved = try StructureSource(file: fixture.file).clipboard
            XCTAssertEqual(saved.objects.count, 2)
            XCTAssertTrue(saved.objects.allSatisfy { $0.data["CustomChest"] == .long(99) && $0.data["Items"] == .list(type: 10, []) })
            XCTAssertEqual(saved.entities?.count, 4)
            XCTAssertTrue(saved.entities?.allSatisfy { $0["CustomCow"] == .long(42) } == true)
            XCTAssertEqual(try Data(contentsOf: input), inputBytes)
            await session.shutdown()
        }
    }
}
