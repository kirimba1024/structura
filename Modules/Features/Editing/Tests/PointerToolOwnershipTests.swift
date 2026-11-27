import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Document

@MainActor final class PointerToolOwnershipTests: XCTestCase {
    func testTerrainChoiceAndOperationStayIndependentAcrossPaintAndSelect() async {
        let document = WorldDocument(world: URL(fileURLWithPath: "/terrain-tool-memory")) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        editing.choosePointerTool(.paint)
        editing.brushModel.brushWidth = 4
        editing.brushModel.brushHeight = 7
        editing.brushModel.brushShape = .cylinder
        editing.brushModel.terrainShape = .square
        editing.brushModel.terrainOperation = .smooth
        editing.brushModel.terrainAmount = 3
        editing.brushModel.applyImmediately = true
        editing.materialModel.blockIdentifier = "minecraft:glass"
        XCTAssertEqual(editing.brushModel.pointerTool, .paint)
        XCTAssertFalse(editing.usesTerrainBrush)
        XCTAssertEqual(editing.brushSettings.shape, .cylinder)
        for tool in [PointerTool.terrain, .select, .terrain, .paint] {
            editing.choosePointerTool(tool)
            XCTAssertEqual(editing.brushModel.pointerTool, tool)
            XCTAssertEqual(editing.usesTerrainBrush, tool == .terrain)
            XCTAssertEqual(editing.brushModel.terrainOperation, .smooth)
            XCTAssertEqual(editing.brushSettings.width, 4)
            XCTAssertEqual(editing.brushModel.brushHeight, 7)
            XCTAssertEqual(editing.brushModel.terrainAmount, 3)
            XCTAssertTrue(editing.brushModel.applyImmediately)
            XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:glass")
        }
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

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
        editing.choosePointerTool(.terrain)
        editing.brushModel.terrainAmount = 3
        editing.brushModel.terrainTargetY = 17
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.propose(erase: false)
        await editing.previewWork.wait()
        let command = try XCTUnwrap(editing.presentedPreview?.edit?.command.identifier, editing.previewDetail)
        let operation = editing.brushModel.terrainOperation
        editing.restorePointerTool(.select)
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        editing.restorePointerTool(.terrain)
        XCTAssertEqual(editing.brushModel.pointerTool, .terrain)
        XCTAssertEqual(editing.brushModel.terrainOperation, operation)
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
