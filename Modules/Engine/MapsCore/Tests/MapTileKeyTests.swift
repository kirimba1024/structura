import MapsCore
import Meshing
import WorldModel
import XCTest

final class MapTileKeyTests: XCTestCase {
    private func key(_ data: NBT) -> MapTileKey {
        MapTileKey(
            state: .init(name: "minecraft:oak_sign", properties: ["rotation": "0"]), biome: "minecraft:plains",
            object: BlockEntity(position: .zero, data: data))
    }

    func testDifferentNormalizedObjectContentsDistributeAcrossHashesAndKeepExactValues() {
        let keys = (0..<512).map { key(.compound(["id": .string("minecraft:sign"), "foreign": .long(Int64($0))])) }
        XCTAssertGreaterThan(Set(keys.map(\.hashValue)).count, 500)
        let values = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($0.element, $0.offset) })
        for (index, key) in keys.enumerated() { XCTAssertEqual(values[key], index) }
    }

    func testEqualNBTAndRestoredBiomeCopiesReuseTheSameObjectIdentity() {
        let first = key(.compound(["z": .long(91), "a": .string("\u{e9}")]))
        let second = key(.compound(["a": .string("\u{e9}"), "z": .long(91)]))
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.hashValue, second.hashValue)
        var copy = first
        copy.biome = "minecraft:desert"
        XCTAssertNotEqual(first, copy)
        copy.biome = first.biome
        XCTAssertEqual([second: 42][copy], 42)
        XCTAssertNotEqual(first, key(.compound(["z": .int(91), "a": .string("\u{e9}")])))
    }

    func testVisuallyEquivalentUnicodeValuesKeepDistinctObjectKeys() {
        let first = key(.compound(["a": .string("\u{e9}")]))
        let second = key(.compound(["a": .string("e\u{301}")]))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set([first, second]).count, 2)
        XCTAssertNil([first: 42][second])
    }
}
