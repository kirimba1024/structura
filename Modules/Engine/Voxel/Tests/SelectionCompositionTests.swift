import Voxel
import WorldModel
import XCTest

final class SelectionCompositionTests: XCTestCase {
    func testCompositionDistinguishesAirExcludedCellsAndMaterials() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let gold = BlockState(name: "minecraft:gold_block", properties: [:])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(6, 1, 1), palette: [.air, stone, gold], indices: [0, 1, 1, 2, BlockClipboard.omitted, 0], objects: [])
        let summary = try SelectionComposition(value)
        XCTAssertEqual(summary.blocks, 3)
        XCTAssertEqual(summary.air, 2)
        XCTAssertEqual(summary.excluded, 1)
        XCTAssertEqual(summary.materials.map(\.id), ["minecraft:stone", "minecraft:gold_block"])
        XCTAssertEqual(summary.materials.map(\.count), [2, 1])
        XCTAssertEqual(summary.dataVersion, 3955)
        XCTAssertThrowsError(try SelectionComposition(value, check: { throw CancellationError() }))
    }
}
