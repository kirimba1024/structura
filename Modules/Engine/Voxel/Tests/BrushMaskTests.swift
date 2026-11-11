import Voxel
import WorldModel
import XCTest

final class BrushMaskTests: XCTestCase {
    func testMixtureWhitespaceKeepsTheExplicitWeightsAndStates() throws {
        for text in ["2*stone;1*dirt", " 2 * stone ; 1 * dirt\n", "\t2\t*\tstone;\n1\t* minecraft:dirt\n"] {
            let pattern = try XCTUnwrap(BlockExpression.pattern(text, seed: 17, gradient: .y), text)
            XCTAssertEqual(
                pattern.entries.map(\.state), [BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:dirt", properties: [:])], text)
            XCTAssertEqual(pattern.entries.map(\.weight), [2, 1], text)
            let box = BlockSelection(BlockPosition(x: -17, y: 0, z: -1), BlockPosition(x: -17, y: 10, z: -1))
            XCTAssertEqual(pattern.state(at: box.lower, in: box), BlockState(name: "minecraft:stone", properties: [:]), text)
            XCTAssertEqual(pattern.state(at: box.upper, in: box), BlockState(name: "minecraft:dirt", properties: [:]), text)
        }
        let edge = try XCTUnwrap(BlockExpression.pattern("1000000 * stone", seed: 0, gradient: nil))
        XCTAssertEqual(edge.entries.map(\.weight), [1_000_000])
        XCTAssertNil(try BlockExpression.pattern(" \t\n", seed: 0, gradient: nil))
    }

    func testMalformedMixturesDoNotSilentlyDropMissingWeightsOrStates() throws {
        for text in [
            "0 * stone", "1000001 * stone", "18446744073709551616 * stone", "-1 * stone", "*stone", "2*", "stone;", ";stone", "stone;;dirt", "2 * * stone",
        ] {
            XCTAssertThrowsError(try BlockExpression.pattern(text, seed: 0, gradient: nil), text)
        }
    }

    func testRadiusOneMasksHaveExactlyTheKnownCells() throws {
        let sphere: [SIMD3<Int>] = [.zero, SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]
        let box: [SIMD3<Int>] = [
            SIMD3(-1, -1, -1), SIMD3(0, -1, -1), SIMD3(1, -1, -1), SIMD3(-1, -1, 0), SIMD3(0, -1, 0), SIMD3(1, -1, 0), SIMD3(-1, -1, 1), SIMD3(0, -1, 1),
            SIMD3(1, -1, 1),
            SIMD3(-1, 0, -1), SIMD3(0, 0, -1), SIMD3(1, 0, -1), SIMD3(-1, 0, 0), SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(-1, 0, 1), SIMD3(0, 0, 1),
            SIMD3(1, 0, 1),
            SIMD3(-1, 1, -1), SIMD3(0, 1, -1), SIMD3(1, 1, -1), SIMD3(-1, 1, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0), SIMD3(-1, 1, 1), SIMD3(0, 1, 1),
            SIMD3(1, 1, 1),
        ]
        let disks: [(BlockAxis, [SIMD3<Int>])] = [
            (.x, [.zero, SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]),
            (.y, [.zero, SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]),
            (.z, [.zero, SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0)]),
        ]
        let cases =
            [(BrushSettings(radius: 1, shape: .sphere), sphere), (BrushSettings(radius: 1, shape: .box), box)]
            + disks.map { (BrushSettings(radius: 1, shape: .disk, axis: $0.0), $0.1) }
        for (settings, expected) in cases {
            XCTAssertEqual(settings.offsets.count, expected.count, "\(settings)")
            XCTAssertEqual(Set(settings.offsets), Set(expected), "\(settings)")
            let center = BlockPosition(x: -17, y: 31, z: 8)
            var stroke = BrushStroke(settings: settings)
            try stroke.append(center)
            let cells = Set(expected.map { BlockPosition(x: center.x + $0.x, y: center.y + $0.y, z: center.z + $0.z) })
            XCTAssertEqual(stroke.cells, cells, "\(settings)")
        }
    }
}
