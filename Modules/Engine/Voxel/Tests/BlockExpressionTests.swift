import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class BlockExpressionTests: XCTestCase {
    func testSinglePaintChoicesKeepExplicitConnectionsAndWaterChoices() throws {
        let identifiers = ["oak_fence[north=true]", "oak_stairs[shape=inner_left,waterlogged=false]", "chest[type=single]", "redstone_wire[east=none]"]
        let choices = try identifiers.map { try SurfacePlacement.choice($0) }
        XCTAssertEqual(choices.map(\.fixedConnections), [["north"], ["shape"], ["type"], ["east"]])
        XCTAssertFalse(choices[1].retainsWater)
        XCTAssertTrue(choices[0].retainsWater)
        XCTAssertTrue(choices[2].retainsWater)
    }

    func testExplicitFenceConnectionSurvivesAutomaticNeighbourCorrections() throws {
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let address = point.column
        let pattern = BlockPattern(try SurfacePlacement.choice("oak_fence[north=true]"))
        var edit = RegionEdit(selection: BlockSelection(point, point), state: pattern.base.state, pattern: pattern, cells: [point])
        edit = try edit.updatingConnections(true)
        let before = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air], indices: Array(repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
        let change = try XCTUnwrap(BlockFill.changes(in: before, edit: edit).first)
        let after = ChunkColumn(address: address, dataVersion: 3955, sections: [0: change.page], sourceBytes: 0, fingerprint: 1)
        var changed = Data(count: 512)
        changed[point.index >> 3] |= 1 << (point.index & 7)
        let corrections = try HorizontalConnections.corrections(
            in: [address: after], before: [address: before], changed: [address: [0: changed]], edits: [edit],
            bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)))
        XCTAssertEqual(after.sections[0]?.state(8, 8, 8).properties["north"], "true")
        var finalState = change.page.state(8, 8, 8)
        for correction in corrections.edits where correction.cells?.contains(point) == true {
            finalState = correction.pattern?.state(at: point) ?? correction.state
        }
        XCTAssertEqual(finalState.properties["north"], "true")
    }

    func testPropertyConditionsRequireBothANameAndAValue() throws {
        for text in ["@=north=true", "@=true", "@north=", "@", "solid & @=axis=x"] {
            XCTAssertThrowsError(try BlockExpression.predicate(text), text)
        }
        let state = BlockState(name: "example:machine", properties: ["axis": "x", "example:mode": "custom"])
        for text in ["@axis=x", "@example:mode=custom"] {
            XCTAssertTrue(try BlockExpression.predicate(text).matches(state, at: .zero, object: nil))
        }
    }

    func testNegationRequiresAnOperandWhileEmptyTopLevelConditionsRemainOptional() throws {
        for text in ["!", "!  ", "!!", "solid & !"] {
            XCTAssertThrowsError(try BlockExpression.predicate(text), text)
        }
        XCTAssertTrue(try BlockExpression.predicate("").matches(.air, at: .zero, object: nil))
        XCTAssertTrue(try BlockExpression.predicate("! air").matches(.init(name: "minecraft:stone", properties: [:]), at: .zero, object: nil))
        XCTAssertFalse(try BlockExpression.predicate("! *").matches(.air, at: .zero, object: nil))
    }

}
