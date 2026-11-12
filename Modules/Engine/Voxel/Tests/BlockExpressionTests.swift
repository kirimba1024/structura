import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class BlockExpressionTests: XCTestCase {
    func testWeightedPaintMixturesKeepExplicitConnectionsAndWaterChoices() throws {
        let identifiers = ["oak_fence[north=true]", "oak_stairs[shape=inner_left,waterlogged=false]", "chest[type=single]", "redstone_wire[east=none]"]
        let text = identifiers.enumerated().map { "\($0.offset + 2)*\($0.element)" }.joined(separator: ";")
        let pattern = try XCTUnwrap(BlockExpression.pattern(text, seed: 7, gradient: .x, manual: true))
        XCTAssertEqual(pattern.entries.map(\.weight), [2, 3, 4, 5])
        XCTAssertEqual(pattern.entries.map(\.fixedConnections), [["north"], ["shape"], ["type"], ["east"]])
        XCTAssertFalse(pattern.entries[1].retainsWater)
        XCTAssertTrue(pattern.entries[0].retainsWater)
        XCTAssertTrue(pattern.entries[2].retainsWater)
    }

    func testExplicitFenceConnectionSurvivesAutomaticNeighbourCorrections() throws {
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let address = point.column
        let pattern = try XCTUnwrap(BlockExpression.pattern("2*oak_fence[north=true]", seed: 0, gradient: nil, manual: true))
        var edit = RegionEdit(selection: BlockSelection(point, point), state: pattern.entries[0].state, pattern: pattern, cells: [point])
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
            finalState = correction.pattern?.state(at: point, in: correction.selection) ?? correction.state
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

    func testMixtureLimitsAreCheckedBeforeResolvingIndividualMaterials() throws {
        let oversized = Array(repeating: "[", count: 65).joined(separator: ";")
        XCTAssertThrowsError(try BlockExpression.pattern(oversized, seed: 0, gradient: nil)) {
            XCTAssertEqual($0.localizedDescription, "Choose 1…64 mixture entries")
        }
        XCTAssertThrowsError(try BlockExpression.pattern(String(repeating: " ", count: 65_537), seed: 0, gradient: nil)) {
            XCTAssertEqual($0.localizedDescription, "Block mixture exceeds 64 KiB")
        }
        let largest = Array(repeating: "stone", count: 64).joined(separator: ";")
        XCTAssertEqual(try BlockExpression.pattern(largest, seed: 0, gradient: nil)?.entries.count, 64)
        let byteBoundary = "stone" + String(repeating: " ", count: 65_536 - 5)
        XCTAssertEqual(try BlockExpression.pattern(byteBoundary, seed: 0, gradient: nil)?.entries.count, 1)
    }
}
