import Document
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class EditLimitsTests: XCTestCase {
    func testMoveCanTouchTwoSelectionBudgetsAndRejectsOversizedCombinedWork() throws {
        func box(_ x: Int) -> BlockSelection {
            BlockSelection(BlockPosition(x: x, y: 0, z: 0), BlockPosition(x: x + 1023, y: 0, z: 15))
        }
        let edits = [RegionEdit(selection: box(0), state: BlockState.air), RegionEdit(selection: box(2048), state: BlockState.air)]
        XCTAssertEqual(try EditLimits.validate(edits).count, 128)
        XCTAssertThrowsError(try EditLimits.validate(edits + [RegionEdit(selection: box(4096), state: BlockState.air)]))
        let large = BlockSelection(BlockPosition.zero, BlockPosition(x: 127, y: 255, z: 127))
        try large.validateEdit()
        XCTAssertThrowsError(
            try EditLimits.validate([RegionEdit(selection: large, state: BlockState.air), RegionEdit(selection: large, state: BlockState.air)]))
    }

    func testRepeatAcceptsItsAdvertisedLimitAndRejectsTheNextCopy() throws {
        XCTAssertEqual(EditLimits.copies, 129)
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState.air], indices: [0], objects: [])
        let point = BlockPosition(x: 0, y: 1, z: 0)
        var placement = PlacementPlan(clipboard: clipboard, origin: point, repeatCount: EditLimits.copies, step: SIMD3(1, 0, 0))
        XCTAssertEqual(try EditProposal.placement(placement).validatedEdits().count, EditLimits.copies)
        placement.repeatCount += 1
        XCTAssertThrowsError(try EditProposal.placement(placement).validatedEdits())
    }

    func test129CopiesStillRespectTheCommandCellAndColumnBudgets() throws {
        let layer = BlockClipboard(
            dataVersion: 3955, size: SIMD3(128, 2, 128), palette: [.air], indices: Array(repeating: 0, count: 32_768), objects: [])
        let overlapping = PlacementPlan(clipboard: layer, origin: .zero, repeatCount: 129)
        XCTAssertThrowsError(try EditProposal.placement(overlapping).validatedEdits()) { error in
            XCTAssertTrue(error.localizedDescription.contains(EditLimits.cells.formatted()), error.localizedDescription)
        }
        let point = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let separated = PlacementPlan(clipboard: point, origin: .zero, repeatCount: 129, step: SIMD3(16, 0, 0))
        XCTAssertThrowsError(try EditProposal.placement(separated).validatedEdits()) { error in
            XCTAssertTrue(error.localizedDescription.contains("128 chunk columns"), error.localizedDescription)
        }
        XCTAssertEqual(EditLimits.gestureCopies, 64)
    }

    func testFullWidthCopyMovesOnTheChunkGridAndRefusesAnExtraColumn() throws {
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(128, 1, 128), palette: [.air], indices: Array(repeating: 0, count: 16_384), objects: [])
        var plan = PlacementPlan(clipboard: clipboard, origin: .init(x: 16, y: 98, z: 16))
        let original = try XCTUnwrap(try EditProposal.placement(plan).validatedEdits().first)
        XCTAssertEqual(original.selection.columnCount, 64)
        plan.origin = .init(x: 17, y: 98, z: 16)
        XCTAssertEqual(plan.selection.columnCount, 72)
        XCTAssertThrowsError(try EditProposal.placement(plan).validatedEdits()) { error in
            XCTAssertTrue(error.localizedDescription.contains("64 chunk columns"))
        }
        plan.origin = .init(x: 32, y: 98, z: 16)
        let moved = try XCTUnwrap(try EditProposal.placement(plan).validatedEdits().first)
        XCTAssertEqual(moved.selection.columnCount, 64)
        XCTAssertEqual(original.selection.lower, .init(x: 16, y: 98, z: 16))
        XCTAssertEqual(moved.selection.lower, plan.origin)
        XCTAssertEqual(plan.clipboard.indices, clipboard.indices)
    }
}
