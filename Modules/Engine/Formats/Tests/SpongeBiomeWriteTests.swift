import Formats
import Foundation
import WorldModel
import XCTest

final class SpongeBiomeWriteTests: XCTestCase {
    func testThreeDimensionalBiomesKeepSparseMultibyteIndicesAndContainerMetadata() throws {
        let original: NBT = .compound([
            "Version": .int(3), "Foreign": .short(321),
            "Biomes": .compound([
                "Palette": palette, "Data": .bytes(Data([0, 128, 1, 128, 128, 1])),
                "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
            ]),
        ])
        let result = try SpongeBiomeWrite.reframed(original, from: SIMD3(3, 1, 1), to: SIMD3(5, 1, 1), offset: SIMD3(1, 0, 0))
        XCTAssertEqual(result["Biomes"]?["Data"], .bytes(Data([0, 0, 128, 1, 128, 128, 1, 128, 128, 1])))
        for key in ["Palette", "Foreign", "Empty"] { XCTAssertEqual(result["Biomes"]?[key], original["Biomes"]?[key]) }
        XCTAssertEqual(result["Foreign"], original["Foreign"])
    }

    func testTwoDimensionalBiomesIgnoreVerticalGrowthAndKeepGlobalIndicesWithoutAPalette() throws {
        let original: NBT = .compound([
            "Version": .int(2), "BiomePalette": palette, "BiomePaletteMax": .long(16385),
            "BiomeData": .bytes(Data([0, 128, 1, 128, 128, 1, 128, 128, 1, 128, 1, 0])), "Foreign": .list(type: 6, []),
        ])
        XCTAssertEqual(
            try SpongeBiomeWrite.reframed(original, from: SIMD3(3, 2, 2), to: SIMD3(3, 9, 2), offset: SIMD3(0, 4, 0)), original)
        let result = try SpongeBiomeWrite.reframed(original, from: SIMD3(3, 2, 2), to: SIMD3(1, 1, 2), offset: SIMD3(-1, 0, 0))
        XCTAssertEqual(result["BiomeData"], .bytes(Data([128, 1, 128, 1])))
        XCTAssertEqual(result["BiomePalette"], palette)
        XCTAssertEqual(result["BiomePaletteMax"], .long(16385))
        XCTAssertEqual(result["Foreign"], original["Foreign"])
        let global: NBT = .compound(["Version": .int(2), "BiomeData": .bytes(Data([160, 31]))])
        let grown = try SpongeBiomeWrite.reframed(global, from: SIMD3(repeating: 1), to: SIMD3(2, 3, 1), offset: .zero)
        XCTAssertEqual(grown["BiomeData"], .bytes(Data([160, 31, 160, 31])))
        XCTAssertNil(grown["BiomePalette"])
    }

    func testChangedFramesRejectUnavailableMalformedOrUnmappedBiomes() throws {
        let valid: [String: NBT] = ["Palette": .compound(["test:biome": .int(0)]), "Data": .bytes(Data([0]))]
        let invalid: [NBT] = [
            .short(0), .compound([:]), .compound(["Data": .bytes(Data([0]))]),
            .compound(valid.merging(["Data": .ints([0])]) { _, new in new }),
            .compound(valid.merging(["Data": .bytes(Data())]) { _, new in new }),
            .compound(valid.merging(["Data": .bytes(Data([0, 0]))]) { _, new in new }),
            .compound(valid.merging(["Data": .bytes(Data([128]))]) { _, new in new }),
            .compound(valid.merging(["Data": .bytes(Data([128, 128, 128, 128, 128]))]) { _, new in new }),
            .compound(valid.merging(["Data": .bytes(Data([255, 255, 255, 255, 15]))]) { _, new in new }),
            .compound(valid.merging(["Data": .bytes(Data([1]))]) { _, new in new }),
            .compound(valid.merging(["Palette": .compound(["test:a": .int(0), "test:b": .int(0)])]) { _, new in new }),
            .compound(valid.merging(["Palette": .compound(["test:a": .long(Int64.max)])]) { _, new in new }),
        ]
        for biomes in invalid {
            let root: NBT = .compound(["Version": .int(3), "Biomes": biomes])
            XCTAssertThrowsError(try SpongeBiomeWrite.reframed(root, from: SIMD3(repeating: 1), to: SIMD3(2, 1, 1), offset: .zero)) {
                XCTAssertTrue($0.localizedDescription.contains("biome"), $0.localizedDescription)
            }
            XCTAssertEqual(try SpongeBiomeWrite.reframed(root, from: SIMD3(repeating: 1), to: SIMD3(repeating: 1), offset: .zero), root)
        }
        for maximum: NBT in [.int(0), .int(128), .string("16385")] {
            let root: NBT = .compound([
                "Version": .int(2), "BiomePalette": palette, "BiomePaletteMax": maximum, "BiomeData": .bytes(Data([0])),
            ])
            XCTAssertThrowsError(try SpongeBiomeWrite.reframed(root, from: SIMD3(repeating: 1), to: SIMD3(2, 1, 1), offset: .zero))
        }
    }

    func testAbsentBiomesAndExtremeOffsetsStayBoundedWithoutInventingAChannel() throws {
        for version in [2, 3] {
            let empty: NBT = .compound(["Version": .int(Int32(version)), "Foreign": .list(type: 4, [])])
            XCTAssertEqual(try SpongeBiomeWrite.reframed(empty, from: SIMD3(repeating: 1), to: SIMD3(2, 1, 1), offset: .zero), empty)
        }
        let root: NBT = .compound([
            "Version": .int(3), "Biomes": .compound(["Palette": palette, "Data": .bytes(Data([0, 128, 1, 128, 128, 1]))]),
        ])
        for (offset, expected) in [(Int.min, Data([128, 128, 1])), (Int.max, Data([0]))] {
            let result = try SpongeBiomeWrite.reframed(root, from: SIMD3(3, 1, 1), to: SIMD3(repeating: 1), offset: SIMD3(offset, 0, 0))
            XCTAssertEqual(result["Biomes"]?["Data"], .bytes(expected))
        }
    }

    private var palette: NBT { .compound(["test:first": .int(0), "minecraft:desert": .int(128), "test:last": .int(16384)]) }
}
