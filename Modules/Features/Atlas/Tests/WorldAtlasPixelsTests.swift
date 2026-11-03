import Atlas
import AtlasCore
import Foundation
import XCTest

final class WorldAtlasPixelsTests: XCTestCase {
    func testCoverageAndMaterialAlphaAreAppliedOnceAndUnknownPixelsStayTransparent() throws {
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 128)
        let count = key.side * key.side
        var colors = Data(repeating: 0, count: count * 4)
        var known = Data(repeating: 0, count: count)
        colors[0] = 255
        colors[3] = 128
        known[0] = 128
        known[1] = 255
        let tile = AtlasTile(
            key: key, sourceKey: "test", rgba: colors, known: known, heights: .init(repeating: .min, count: count),
            linear: Data(count: count * 16), weights: Data(count: count * 8), columns: 0, knownSourceCells: 0)
        let image = WorldAtlasImage(tile)
        let pixels = try image.pixels(paper: .init(1, 1, 1, 1))
        XCTAssertEqual(Array(pixels[0..<4]), [128, 64, 64, 128])
        XCTAssertEqual(Array(pixels[4..<8]), [255, 255, 255, 255])
        XCTAssertEqual(Array(pixels[8..<12]), [0, 0, 0, 0])
        XCTAssertThrowsError(try image.pixels(paper: .init(1, 1, 1, 1), check: { throw CancellationError() }))
    }
}
