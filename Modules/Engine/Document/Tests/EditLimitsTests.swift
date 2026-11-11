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
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState.air], indices: [0], objects: [])
        let point = BlockPosition(x: 0, y: 1, z: 0)
        var placement = PlacementPlan(clipboard: clipboard, origin: point, repeatCount: EditLimits.copies, step: SIMD3(1, 0, 0))
        XCTAssertEqual(try EditProposal.placement(placement).validatedEdits().count, EditLimits.copies)
        placement.repeatCount += 1
        XCTAssertThrowsError(try EditProposal.placement(placement).validatedEdits())
    }
}
