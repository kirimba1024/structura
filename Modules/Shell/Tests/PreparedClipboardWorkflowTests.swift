import Document
import Editing
import Formats
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PreparedClipboardWorkflowTests: XCTestCase {
    private let chest = BlockPosition(x: 5, y: 1, z: 5)
    private let selection = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 7, y: 3, z: 7))

    private func prepare(_ mode: Int, in editing: EditingSession) {
        if mode == 2 {
            editing.prepareProtectedSpace(.envelope)
        } else if mode == 0 {
            editing.trimCopyMargins = true
            editing.copy()
        } else {
            editing.preparePlacementClipboard(trimOnly: false)
        }
    }

    func testPreparedCopiesRespectCellsAndShapeAndKeepSourceCoordinates() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let cases: [(BlockSelection, SelectionShape, Set<BlockPosition>?, Int)] = [
            (selection, .box, nil, 2),
            (selection, .box, [chest], 0),
            (BlockSelection(.zero, .init(x: 6, y: 3, z: 6)), .walls, nil, 0),
        ]
        for mode in 0..<3 {
            for (bounds, shape, cells, creatures) in cases {
                editing.select(bounds)
                editing.selectionModel.shape = shape
                editing.selectionModel.thickness = 2
                editing.selectedCells = cells
                let sourceSelection = try XCTUnwrap(editing.selectionRequest)
                prepare(mode, in: editing)
                await editing.waitForAction()
                let copied = try XCTUnwrap(editing.clipboard, editing.statusModel.message)
                let origin = try XCTUnwrap(editing.clipboardOrigin)
                XCTAssertEqual(copied.objects.count, 1)
                XCTAssertEqual(copied.objects.first?.position, chest - origin)
                XCTAssertEqual(copied.objects.first?.data["CustomChest"], .long(99))
                XCTAssertEqual(copied.objects.first?.data["Items"], .list(type: 10, []))
                XCTAssertEqual(copied.entities?.count ?? 0, creatures)
                XCTAssertTrue((copied.entities ?? []).allSatisfy { $0["CustomCow"] == .long(42) })
                if mode != 2 {
                    XCTAssertEqual(origin, creatures == 2 ? .init(x: 2, y: 1, z: 2) : chest)
                    XCTAssertEqual(copied.size, creatures == 2 ? SIMD3(4, 1, 4) : SIMD3(repeating: 1))
                }
                XCTAssertNil(editing.preview)
                editing.select(BlockSelection(.zero, .zero))
                XCTAssertTrue(fixture.session.canRestoreCopiedSelection)
                fixture.session.restoreCopiedSelection()
                XCTAssertEqual(editing.selectionRequest, sourceSelection)
                let history = await editing.document.history()
                let status = await editing.document.status()
                XCTAssertTrue(history.entries.isEmpty)
                XCTAssertFalse(status.isDirty)
                XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            }
        }
        await fixture.session.shutdown()
    }

    func testPreparedCopiesUseVirtualContentsAndPreserveOptionalSourcePosition() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let origins: [BlockPosition?] = [nil, .init(x: 40, y: 5, z: 40)]
        for origin in origins {
            for mode in 0..<3 {
                editing.select(BlockSelection(.zero, .zero))
                editing.showVirtual(fixture.value, name: "Separate copy", origin: origin)
                let id = editing.virtualStructure?.id
                prepare(mode, in: editing)
                await editing.waitForAction()
                let result = try XCTUnwrap(editing.clipboard, editing.statusModel.message)
                XCTAssertEqual(result.objects.count, 1)
                XCTAssertEqual(result.objects.first?.data["CustomChest"], .long(99))
                XCTAssertEqual(result.objects.first?.data["Items"], .list(type: 10, []))
                XCTAssertEqual(result.entities?.count, 2)
                XCTAssertTrue(result.entities?.allSatisfy { $0["CustomCow"] == .long(42) } == true)
                if let origin {
                    let preparedOrigin = try XCTUnwrap(editing.clipboardOrigin)
                    XCTAssertEqual(result.objects.first?.position, origin + chest - preparedOrigin)
                    if mode != 2 { XCTAssertEqual(preparedOrigin, origin + .init(x: 2, y: 1, z: 2)) }
                } else {
                    XCTAssertNil(editing.clipboardOrigin)
                }
                XCTAssertEqual(editing.virtualStructure?.id, id)
                XCTAssertEqual(editing.virtualStructure?.value.objects, fixture.value.objects)
                XCTAssertNil(editing.preview)
                XCTAssertFalse(editing.canRestoreCopiedSelection)
            }
        }
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await fixture.session.shutdown()
    }

    func testTrimmedCopyPreviewsAppliesUndoesRedoesAndSavesWithoutChangingItsSource() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = try await editing.document.readSelection(selection)
        editing.select(selection)
        editing.trimCopyMargins = true
        editing.copy()
        await editing.waitForAction()
        let copied = try XCTUnwrap(editing.clipboard)
        let origin = try XCTUnwrap(editing.clipboardOrigin)
        editing.pasteAtOriginalPosition()
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 2, y: 1, z: 2))
        XCTAssertEqual(origin, editing.preview?.placement?.origin)
        editing.cancel()
        let destination = BlockPosition(x: 12, y: 2, z: 12)
        editing.choose(destination, extending: false)
        editing.paste(followCursor: false)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, destination)
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        let accepted = await editing.document.history()
        XCTAssertEqual(accepted.entries.count, 1)
        XCTAssertEqual(accepted.cursor, 1)
        let pasted = try await editing.document.readSelection(copied.selection(at: destination))
        XCTAssertEqual(pasted.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(pasted.entities?.count, 2)
        let untouched = try await editing.document.readSelection(selection)
        XCTAssertEqual(untouched.objects, source.objects)
        XCTAssertEqual(untouched.entities, source.entities)
        XCTAssertEqual(untouched.indices, source.indices)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(copied.selection(at: destination))
        XCTAssertTrue(undone.objects.isEmpty)
        XCTAssertTrue(undone.entities?.isEmpty ?? true)
        XCTAssertTrue(undone.indices.allSatisfy { undone.palette[Int($0)].isAir })
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.readSelection(copied.selection(at: destination))
        XCTAssertEqual(redone.objects, pasted.objects)
        XCTAssertEqual(redone.entities, pasted.entities)
        editing.save()
        await editing.settleCurrentAction()
        let saved = await editing.document.status()
        XCTAssertFalse(saved.isDirty, editing.statusModel.fileMessage)
        let reopened = try StructureSource(file: fixture.file).clipboard
        XCTAssertEqual(reopened.objects.count, 2)
        XCTAssertTrue(reopened.objects.allSatisfy { $0.data["CustomChest"] == .long(99) && $0.data["Items"] == .list(type: 10, []) })
        XCTAssertEqual(reopened.entities?.count, 4)
        XCTAssertTrue(reopened.entities?.allSatisfy { $0["CustomCow"] == .long(42) } == true)
        await fixture.session.shutdown()
    }

    func testDelayedPreparationCannotOverwriteNewerClipboardOrPublishAfterCancelOrRetire() async throws {
        for mode in 0..<3 {
            let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
            defer { fixture.remove() }
            let original = try Data(contentsOf: fixture.file)
            await fixture.open()
            let editing = try XCTUnwrap(fixture.session.editing)
            editing.select(selection)
            editing.retainClipboard(fixture.value)
            var requests = 0
            var completed = 0
            editing.clipboardWillCopy = { requests += 1 }
            editing.clipboardCopied = { _, _ in completed += 1 }
            let release = DispatchSemaphore(value: 0)
            let started = expectation(description: "Preparation worker held")
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [started], timeout: 5)
            prepare(mode, in: editing)
            XCTAssertTrue(editing.busy)
            prepare(mode, in: editing)
            XCTAssertEqual(requests, 1)
            let newer = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
            if mode == 0 { editing.retainClipboard(newer) }
            if mode == 1 { editing.cancel() }
            if mode == 2 { editing.retire() }
            release.signal()
            try await holding.value
            await editing.settleCurrentAction()
            XCTAssertEqual(editing.clipboard?.size, mode == 0 ? newer.size : fixture.value.size)
            XCTAssertEqual(completed, 0)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            await fixture.session.shutdown()
        }
    }
}
