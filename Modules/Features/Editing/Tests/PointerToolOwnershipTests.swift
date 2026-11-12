import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Document

@MainActor final class PointerToolOwnershipTests: XCTestCase {
    func testNavigationRestoresTheToolWithoutChangingPreviewOrTerrainSettings() async throws {
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let column = ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
        let document = WorldDocument(world: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document) { _ in }
        editing.setCorner(point, second: false)
        editing.choosePointerTool(.paint, terrain: true)
        editing.brushModel.terrainAmount = 3
        editing.brushModel.terrainTargetY = 17
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.propose(erase: false)
        await editing.previewWork.wait()
        let command = try XCTUnwrap(editing.presentedPreview?.edit?.command.identifier, editing.previewDetail)
        let operation = editing.brushModel.brushOperation
        let remembered = editing.brushModel.lastTerrainOperation
        editing.restorePointerTool(.select)
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        editing.restorePointerTool(.paint)
        XCTAssertEqual(editing.brushModel.pointerTool, .paint)
        XCTAssertEqual(editing.brushModel.brushOperation, operation)
        XCTAssertEqual(editing.brushModel.lastTerrainOperation, remembered)
        XCTAssertEqual(editing.brushModel.terrainAmount, 3)
        XCTAssertEqual(editing.brushModel.terrainTargetY, 17)
        XCTAssertEqual(editing.presentedPreview?.edit?.command.identifier, command)
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    func testRetiredOwnerRejectsNavigationRestoration() async {
        let document = WorldDocument(world: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        editing.choosePointerTool(.erase)
        editing.retire()
        editing.restorePointerTool(.paint)
        XCTAssertEqual(editing.brushModel.pointerTool, .erase)
        await editing.finish()
    }
}
