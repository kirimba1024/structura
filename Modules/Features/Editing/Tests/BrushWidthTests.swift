import Document
import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@MainActor final class BrushWidthTests: XCTestCase {
    func testEveryIntegerWidthSurvivesInputAndOnlyTheBoundsClamp() {
        let model = EditingBrushModel()
        for width in 1...33 {
            model.brushWidth = width
            XCTAssertEqual(model.brushWidth, width)
        }
        for input in [Int.min, -1, 0] {
            model.brushWidth = input
            XCTAssertEqual(model.brushWidth, 1)
        }
        for input in [34, Int.max] {
            model.brushWidth = input
            XCTAssertEqual(model.brushWidth, 33)
        }
    }

    func testPaintEraseAndTerrainKeepTheSameEvenWidthWithSeparateHeightAndAmount() async {
        let document = WorldDocument(world: URL(fileURLWithPath: "/brush-width-memory")) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        editing.brushModel.brushHeight = 7
        editing.brushModel.terrainAmount = 3
        editing.brushModel.brushShape = .box
        editing.brushModel.terrainShape = .square
        editing.brushModel.brushWidth = 2
        for (tool, terrain) in [(PointerTool.paint, false), (.erase, false), (.paint, true)] {
            editing.choosePointerTool(tool, terrain: terrain)
            XCTAssertEqual(editing.brushSettings.width, 2)
            XCTAssertEqual(editing.brushSettings.offsets.count, terrain ? 4 : 8)
            XCTAssertEqual(editing.brushModel.brushHeight, 7)
            XCTAssertEqual(editing.brushModel.terrainAmount, 3)
        }
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }
}
