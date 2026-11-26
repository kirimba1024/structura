import WorldModel
import XCTest

final class BlockEqualityTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])

    func testPalettePermutationsAndUnusedEntriesKeepTheSameBlocksAndHoles() throws {
        let source = value([stone, glass], [0, 1, BlockClipboard.omitted, 0])
        let choices: [[BlockState]] = [
            [stone, glass], [glass, stone], [.air, stone, glass], [glass, .air, stone], [stone, glass, .air],
        ]
        for palette in choices {
            let indices = source.indices.map { index in
                index == BlockClipboard.omitted ? index : UInt32(palette.firstIndex(of: source.palette[Int(index)])!)
            }
            let other = value(palette, indices)
            try source.validate()
            try other.validate()
            for x in 0..<4 { XCTAssertEqual(source.state(.init(x: x, y: 0, z: 0)), other.state(.init(x: x, y: 0, z: 0))) }
            XCTAssertTrue(source.hasSameBlocks(as: other))
            XCTAssertTrue(other.hasSameBlocks(as: source))
        }
        XCTAssertTrue(value([stone, glass, .air], [0, 1, BlockClipboard.omitted, 0]).hasSameBlocks(as: source))
    }

    func testChangedBlockPropertiesOrAirReplacingAHoleAreDifferent() {
        let source = value([stone, glass], [0, 1, BlockClipboard.omitted, 0])
        XCTAssertFalse(source.hasSameBlocks(as: value([stone, glass], [0, 0, BlockClipboard.omitted, 0])))
        XCTAssertFalse(source.hasSameBlocks(as: value([stone, glass, .air], [0, 1, 2, 0])))
        let vertical = BlockState(name: "minecraft:oak_log", properties: ["axis": "y"])
        let horizontal = BlockState(name: "minecraft:oak_log", properties: ["axis": "x"])
        XCTAssertFalse(value([vertical], [0, 0, 0, 0]).hasSameBlocks(as: value([horizontal], [0, 0, 0, 0])))
    }

    func testEqualIndexArraysCannotHideDifferentDimensionsOrPalettes() {
        let source = value([stone], [0, 0, 0, 0])
        XCTAssertFalse(source.hasSameBlocks(as: value([glass], [0, 0, 0, 0])))
        let reshaped = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 2, 1), palette: [stone], indices: [0, 0, 0, 0], objects: [])
        XCTAssertFalse(source.hasSameBlocks(as: reshaped))
        XCTAssertFalse(source.hasSameBlocks(as: value([stone], [0, 0])))
    }

    func testVersionObjectsAndEntitiesKeepTheirSeparateMeaning() {
        let barrel = BlockState(name: "minecraft:barrel", properties: ["facing": "north", "open": "false"])
        let source = value([barrel], [0, 0, 0, 0])
        let other = BlockClipboard(
            dataVersion: 3700, size: source.size, palette: source.palette, indices: source.indices,
            objects: [.init(position: .zero, data: .compound(["id": .string("minecraft:barrel"), "Foreign": .long(7)]))],
            entities: [
                .compound(["id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 1]), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])])
            ])
        XCTAssertTrue(source.hasSameBlocks(as: other))
        XCTAssertNotEqual(source.dataVersion, other.dataVersion)
        XCTAssertNotEqual(source.objects, other.objects)
        XCTAssertNotEqual(source.entities, other.entities)
    }

    private func value(_ palette: [BlockState], _ indices: [UInt32]) -> BlockClipboard {
        .init(dataVersion: 3955, size: SIMD3(4, 1, 1), palette: palette, indices: indices, objects: [])
    }
}
