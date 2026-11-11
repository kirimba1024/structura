import Assets
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class MapTileCacheTests: XCTestCase {
    func testCanonicalBiomesKeepExactPixelsForModelsFluidsAndEverySide() throws {
        let materials = try TestResources.materials()
        let cache = MapTileCache()
        let states = [
            BlockState(name: "minecraft:stone", properties: [:]),
            BlockState(name: "minecraft:grass_block", properties: ["snowy": "false"]),
            BlockState(name: "minecraft:oak_leaves", properties: ["persistent": "true", "distance": "7"]),
            BlockState(name: "minecraft:spruce_leaves", properties: [:]),
            BlockState(name: "minecraft:oak_slab", properties: ["type": "bottom", "waterlogged": "true"]),
            BlockState(name: "minecraft:water", properties: ["level": "3"]),
            BlockState(name: "minecraft:lava", properties: ["level": "4"]),
            BlockState(name: "minecraft:water_cauldron", properties: ["level": "2"]),
        ]
        for projection in OrthographicProjection.allCases {
            for biome in ["minecraft:plains", "minecraft:swamp", "minecraft:desert"] {
                for state in states {
                    let covered = FluidKind.of(state) > 0
                    for fills in covered ? [false, true] : [false] {
                        let block = MapTileKey(state: state, biome: biome, coveredFluid: fills)
                        var palette = [state]
                        if fills { palette.append(BlockState(name: FluidKind.of(state) == 2 ? "minecraft:lava" : "minecraft:water", properties: [:])) }
                        let value = BlockClipboard(
                            dataVersion: 3955, size: SIMD3(1, palette.count, 1), palette: palette,
                            indices: palette.indices.map(UInt32.init), objects: [])
                        let mesh = try SurfaceMesh.build(value.compactingPalette(), materials: materials, biome: biome)
                        let expected = try OrthographicRaster.tile(mesh, materials: materials, projection: projection, side: 16)
                        let actual = try cache.tile([block], projection: projection, materials: materials)
                        XCTAssertEqual(actual.pixels, expected.pixels, "\(state.identifier) / \(biome) / \(projection) / covered \(fills)")
                    }
                }
            }
        }
        let plain = MapTileCache()
        let stone = states[0]
        for biome in ["minecraft:plains", "minecraft:swamp", "minecraft:desert"] {
            _ = try plain.tile([MapTileKey(state: stone, biome: biome)], projection: .north, materials: materials)
        }
        XCTAssertEqual(plain.statistics.builds, 1)
        XCTAssertEqual(plain.statistics.hits, 2)
    }

    func testChangingMaterialsCannotReturnAnOldImage() throws {
        let cache = MapTileCache()
        let block = MapTileKey(state: BlockState(name: "minecraft:stone", properties: [:]), biome: "minecraft:plains")
        let red = materials([200, 20, 20, 255])
        let blue = materials([20, 20, 200, 255])
        let a = try cache.tile([block], projection: .north, materials: red)
        let b = try cache.tile([block], projection: .north, materials: blue)
        XCTAssertNotEqual(a.pixels, b.pixels)
        XCTAssertEqual(cache.statistics.builds, 2)
        XCTAssertEqual(try cache.tile([block], projection: .north, materials: red).pixels, a.pixels)
        XCTAssertEqual(cache.statistics.hits, 1)
    }

    func testEvictionKeepsFrequentlyUsedTilesWithinCountAndByteBudgets() throws {
        let cache = MapTileCache(countLimit: 4, byteLimit: 32 << 10)
        let materials = materials([80, 130, 180, 255])
        func tile(_ name: String) throws {
            _ = try cache.tile(
                [MapTileKey(state: BlockState(name: "mod:" + name, properties: [:]), biome: "mod:biome")], projection: .north, materials: materials)
        }
        for name in ["hot", "b", "c", "d", "e", "hot"] { try tile(name) }
        let before = cache.statistics
        for i in 0..<16 {
            try tile("hot")
            try tile("cold_\(i)")
            XCTAssertLessThanOrEqual(cache.statistics.entries, 4)
            XCTAssertLessThanOrEqual(cache.statistics.bytes, 32 << 10)
        }
        XCTAssertEqual(cache.statistics.builds - before.builds, 16)
        XCTAssertEqual(cache.statistics.hits - before.hits, 16)
        let disabled = MapTileCache(countLimit: 0)
        let block = MapTileKey(state: BlockState(name: "minecraft:stone", properties: [:]), biome: "minecraft:plains")
        _ = try disabled.tile([block], projection: .north, materials: materials)
        XCTAssertEqual(disabled.statistics.entries, 0)
        let oversized = MapTileCache(byteLimit: 1024)
        _ = try oversized.tile([block], projection: .north, materials: materials)
        XCTAssertEqual(oversized.statistics.bytes, 0)
        let distinct = MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(180), 20, 20, 255], count: 256).flatMap { $0 }),
                TexturePixels(name: "dirt", rgba: Array(repeating: [UInt8(20), 180, 20, 255], count: 256).flatMap { $0 }),
                TexturePixels(name: "sand", rgba: Array(repeating: [UInt8(20), 20, 180, 255], count: 256).flatMap { $0 }),
            ], layers: ["stone": 0, "dirt": 1, "sand": 2])
        let small = MapTileCache(countLimit: 2, byteLimit: 16 << 10)
        let original = try small.texture([block], projection: .north, materials: distinct)
        for name in ["dirt", "sand"] {
            _ = try small.texture(
                [MapTileKey(state: BlockState(name: "minecraft:" + name, properties: [:]), biome: "minecraft:plains")], projection: .north, materials: distinct)
        }
        let restored = try small.texture([block], projection: .north, materials: distinct)
        XCTAssertEqual(original.image.pixels, restored.image.pixels)
        XCTAssertNotEqual(original.identity, restored.identity)
        XCTAssertLessThanOrEqual(small.statistics.entries, 2)
        XCTAssertLessThanOrEqual(small.statistics.bytes, 16 << 10)
    }

    func testCompositeOrderPreservesCutoutHolesAndOpaqueCoverage() throws {
        let pixels = (0..<256).flatMap { i -> [UInt8] in [20, 210, 20, (4..<12).contains(i % 16) ? 255 : 0] }
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(180), 30, 40, 255], count: 256).flatMap { $0 }),
                TexturePixels(name: "oak_leaves", rgba: pixels),
            ], layers: ["stone": 0, "oak_leaves": 1])
        let stone = MapTileKey(state: BlockState(name: "minecraft:stone", properties: [:]), biome: "minecraft:plains")
        let leaves = MapTileKey(state: BlockState(name: "minecraft:oak_leaves", properties: [:]), biome: "minecraft:swamp")
        let cache = MapTileCache()
        let front = try cache.tile([leaves], projection: .north, materials: materials)
        XCTAssertTrue(stride(from: 3, to: 1024, by: 4).contains { front.pixels[$0] == 0 })
        let back = try cache.tile([stone], projection: .north, materials: materials)
        let result = try cache.tile([leaves, stone], projection: .north, materials: materials)
        for i in stride(from: 0, to: 1024, by: 4) {
            let expected = front.pixels[i + 3] == 0 ? back.pixels : front.pixels
            XCTAssertEqual(Array(result.pixels[i..<i + 4]), Array(expected[i..<i + 4]))
        }
        XCTAssertEqual(try cache.tile([stone, leaves], projection: .north, materials: materials).pixels, back.pixels)
    }

    func testEquivalentRenderedLayersShareCompositionAndOpaqueImagesStopLaterWork() throws {
        let leaves = TexturePixels(name: "oak_leaves", rgba: (0..<256).flatMap { i -> [UInt8] in [20, 210, 20, (4..<12).contains(i % 16) ? 255 : 0] })
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(180), 30, 40, 255], count: 256).flatMap { $0 }), leaves],
            layers: ["stone": 0, "oak_leaves": 1])
        let cache = MapTileCache()
        func block(_ name: String, _ variant: String) -> MapTileKey {
            MapTileKey(state: BlockState(name: "minecraft:" + name, properties: ["unused": variant]), biome: "minecraft:plains")
        }
        let a = try cache.tile([block("oak_leaves", "a"), block("stone", "a")], projection: .north, materials: materials)
        let b = try cache.tile([block("oak_leaves", "b"), block("stone", "b")], projection: .north, materials: materials)
        XCTAssertEqual(a.pixels, b.pixels)
        XCTAssertEqual(cache.statistics.blocks, 4)
        XCTAssertEqual(cache.statistics.composites, 1)
        var builder = MapTextureBuilder(cache: cache, projection: .north, materials: materials)
        let first = try builder.index([block("oak_leaves", "a"), block("stone", "a")])
        let second = try builder.index([block("oak_leaves", "b"), block("stone", "b")])
        XCTAssertEqual(first, second)
        XCTAssertEqual(builder.tiles.count, 1)
        let before = cache.statistics.blocks
        _ = try cache.tile([block("stone", "a"), block("stone", "never_rendered")], projection: .north, materials: materials)
        XCTAssertEqual(cache.statistics.blocks, before)
    }

    private func materials(_ color: [UInt8]) -> MaterialLibrary {
        MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: color, count: 256).flatMap { $0 })], layers: ["stone": 0])
    }
}
