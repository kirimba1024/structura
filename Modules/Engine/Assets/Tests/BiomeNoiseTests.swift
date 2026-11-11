import Assets
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class BiomeNoiseTests: XCTestCase {
    func testBiomeInfoNoiseMatchesMinecraftSwampColors() {
        let oracle: [(Int, Int, Double, Bool)] = [
            (0, 0, 0.0, false), (1, 0, 0.09803943319931264, false), (0, 1, 0.0, false), (15, 15, -0.2389894218148652, true),
            (-1, -1, -0.09764257491368801, false), (100, -37, -0.2997217668366539, true), (-2000, 1234, 0.47520755982513774, false),
            (123456, -654321, 0.8287936489652469, false), (29_999_999, -29_999_999, 0.09764257550110042, false), (7, 300, 0.12604059266221831, false),
            (-500, -500, -0.043121993111989644, false), (64, 64, -0.4989446630832695, true), (-65, 33, 0.1037126363134014, false),
            (2048, -4096, -0.21770631242772456, true), (31, -17, -0.2944434718414178, true),
        ]
        let low = BiomeColors.packed(0x4c763c)
        let high = BiomeColors.packed(0x6a7039)
        for (x, z, value, dark) in oracle {
            XCTAssertEqual(SimplexNoise.biomeInfo.value(Double(x) * 0.0225, Double(z) * 0.0225), value, accuracy: 1e-15, "\(x), \(z)")
            XCTAssertEqual(BiomeColors.swampGrass(x: x, z: z), dark ? low : high, "\(x), \(z)")
        }
        var dark = 0
        for x in -256..<256 { for z in -256..<256 where BiomeColors.swampGrass(x: x, z: z) == low { dark += 1 } }
        XCTAssertEqual(dark, 113_072)
    }

    func testJavaRandomSequenceMatchesTheLegacyGenerator() {
        var random = LegacyRandom(seed: 42)
        XCTAssertEqual([10, 10, 10, 256, 255, 100_000].map { random.nextInt($0) }, [0, 3, 8, 12, 60, 87525])
        XCTAssertEqual(random.nextDouble(), 0.27707849007413665)
        var negative = LegacyRandom(seed: -7)
        XCTAssertEqual(negative.nextInt(1), 0)
        XCTAssertEqual(negative.nextInt(Int32.max), 1_935_951_297)
        XCTAssertEqual(negative.nextDouble(), 0.6731811902798038)
    }

    func testBiomeTintedBlocksFollowMinecraftColorProviders() {
        let colors = BiomeColors(entries: [
            "minecraft:swamp": .init(grass: 1, foliage: 2, water: 3, swamp: true), "minecraft:plains": .init(grass: 4, foliage: 5, water: 6),
        ])
        func state(_ name: String) -> BlockState { BlockState(name: "minecraft:" + name, properties: [:]) }
        XCTAssertEqual(colors.tint(state("vine"), biome: "minecraft:plains", x: 0, z: 0, otherwise: 9), 5)
        XCTAssertEqual(colors.tint(state("sugar_cane"), biome: "minecraft:plains", x: 0, z: 0, otherwise: 9), 4)
        XCTAssertEqual(colors.tint(state("pink_petals"), biome: "minecraft:plains", x: 0, z: 0, otherwise: 9), 4)
        XCTAssertEqual(colors.tint(state("water_cauldron"), biome: "minecraft:plains", x: 0, z: 0, otherwise: 9), 6)
        XCTAssertEqual(colors.tint(state("spruce_leaves"), biome: "minecraft:plains", x: 0, z: 0, otherwise: 9), 9)
        XCTAssertEqual(colors.tint(state("oak_leaves"), biome: "minecraft:swamp", x: 0, z: 0, otherwise: 9), 2)
        XCTAssertEqual(colors.tint(state("grass_block"), biome: "minecraft:swamp", x: 15, z: 15, otherwise: 9), BiomeColors.packed(0x4c763c))
        XCTAssertEqual(colors.tint(state("grass_block"), biome: "minecraft:swamp", x: 0, z: 0, otherwise: 9), BiomeColors.packed(0x6a7039))
    }
}
