import Document
import Editing
import Formats
import Foundation
import Meshing
import WorldFiles
import WorldModel
import XCTest

@MainActor final class ShapePreviewTests: XCTestCase {
    func testExpandWithoutRoomLeavesTheFormReadyForARealEditAndOneUndo() async throws {
        let stone = try BlockCatalog.resolve("stone")
        let gold = try BlockCatalog.resolve("gold_block")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone, .air], indices: [0, 1], objects: [])
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/shape-preview.nbt"))
        let document = WorldDocument(world: source.file, bounds: source.bounds, context: DocumentPersistence.structure(source)) { address in
            source.columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let editing = EditingSession(
            document: document, structure: source, showPreview: { $0.map { PreparedPreview(origin: $0.origin) } }, changed: { _ in })
        editing.setApplyImmediately(false)
        editing.shapeModel.material = gold.name
        await editing.refreshStatus()
        editing.select(BlockSelection(.zero, .zero))
        await editing.waitForSelection()
        editing.proposeMorphology(dilate: true)
        await editing.waitForAction()
        await editing.previewWork.wait()

        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertFalse(editing.busy)
        XCTAssertEqual(editing.shapeNoChangeMessage, "Expand needs a known empty cell next to the shape inside the current bounds.")
        let noChangeHistory = await document.history()
        XCTAssertTrue(noChangeHistory.entries.isEmpty)

        editing.shapeModel.radius = 2
        XCTAssertNil(editing.shapeNoChangeMessage)
        editing.shapeModel.radius = 1
        editing.select(source.bounds)
        await editing.waitForSelection()
        XCTAssertNil(editing.shapeNoChangeMessage)
        editing.proposeMorphology(dilate: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        editing.apply()
        await editing.waitForDataChange()
        let applied = try await document.readSelection(source.bounds)
        let history = await document.history()
        XCTAssertEqual(applied.state(.zero), stone)
        XCTAssertEqual(applied.state(.init(x: 1, y: 0, z: 0)), gold)
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForDataChange()
        let restored = try await document.readSelection(source.bounds)
        let status = await document.status()
        XCTAssertTrue(restored.hasSameBlocks(as: value))
        XCTAssertFalse(status.isDirty)
        await editing.finish()
    }
}
