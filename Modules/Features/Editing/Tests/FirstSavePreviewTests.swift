import Document
import Editing
import Formats
import Foundation
import Meshing
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class FirstSavePreviewTests: XCTestCase {
    func testFirstSaveWaitsForApplyOrCancelAndLaterSaveWritesAcceptedBlocksWithAPreview() async throws {
        let stone = try BlockCatalog.resolve("stone")
        let gold = try BlockCatalog.resolve("gold_block")
        let cell = BlockSelection(.zero, .zero)
        let preview = try EditProposal.edit(RegionEdit(selection: cell, state: stone), label: "Paint stone")
        let restriction = "Apply or cancel the preview before saving this new structure."

        for applying in [true, false] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
            let source = try StructureSource(value: value, file: folder.appendingPathComponent("Untitled.nbt"))
            let document = DocumentContent(world: source.file, structure: source, persistence: DocumentPersistence.structure(source)).document
            let destination = folder.appendingPathComponent("Saved.nbt")
            var choices = 0
            let editing = EditingSession(
                document: document, structure: source,
                chooseFirstSaveFile: {
                    choices += 1
                    return destination
                }, showPreview: { $0.map { PreparedPreview(origin: $0.origin) } }
            ) { _ in }
            editing.isNewStructure = true
            await editing.refreshStatus()

            XCTAssertTrue(editing.submit(preview, immediately: false))
            await editing.previewWork.wait()
            XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
            XCTAssertEqual(editing.firstSavePreviewRestriction, restriction)
            editing.save()
            XCTAssertEqual(editing.statusModel.fileMessage, restriction)
            XCTAssertFalse(editing.fileBusy)
            do {
                try await editing.saveAccepted(refreshView: false)
                XCTFail("Saved an unaccepted preview")
            } catch {
                XCTAssertEqual(error.localizedDescription, restriction)
            }
            XCTAssertEqual(choices, 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

            if applying { editing.apply() } else { editing.cancel() }
            await editing.waitForDataChange()
            XCTAssertNil(editing.preview)
            XCTAssertNil(editing.firstSavePreviewRestriction)
            editing.save()
            await editing.waitForAcceptedWrites()
            XCTAssertEqual(choices, 1, editing.statusModel.fileMessage)
            XCTAssertFalse(editing.isNewStructure)
            XCTAssertEqual(try StructureFormat.read(destination).state(.zero), applying ? stone : .air)

            editing.perform { document, id in try await document.fill(cell, with: gold, id: id) }
            await editing.waitForAction()
            let accepted = try await document.readSelection(cell)
            XCTAssertEqual(accepted.state(.zero), gold, editing.statusModel.message)
            XCTAssertTrue(editing.hasUnsavedChanges)
            XCTAssertTrue(editing.submit(preview, immediately: false))
            await editing.previewWork.wait()
            let shown = editing.previewHistoryState
            XCTAssertNotNil(editing.preview)
            XCTAssertNil(editing.firstSavePreviewRestriction)
            editing.save()
            XCTAssertTrue(editing.fileBusy, editing.statusModel.fileMessage)
            await editing.waitForAcceptedWrites()
            XCTAssertEqual(try StructureFormat.read(destination).state(.zero), gold, editing.statusModel.fileMessage)
            XCTAssertEqual(editing.previewHistoryState, shown)
            XCTAssertEqual(choices, 1)
            await editing.finish()
        }
    }
}
