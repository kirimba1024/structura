import Assets
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

final class TerrainMaterialTests: XCTestCase {
    private let materials = [
        "stone", "deepslate", "calcite", "tuff", "dirt", "grass_block", "mud", "clay", "sand", "red_sand", "gravel",
        "snow_block", "powder_snow", "ice", "packed_ice", "blue_ice", "frosted_ice", "terracotta", "red_terracotta",
        "netherrack", "soul_sand", "soul_soil", "basalt", "blackstone", "crimson_nylium", "warped_nylium", "end_stone",
        "moss_block", "dripstone_block", "smooth_basalt", "obsidian", "magma_block", "amethyst_block",
    ]

    func testNaturalMaterialsUseEveryTerrainOperationAtThePointedLayer() throws {
        let catalog = try BlockCatalog.shared.get()
        for name in materials {
            let state = try BlockCatalog.resolve(name)
            for moving in [false, true] {
                for operation in [TerrainOperation.raise, .lower, .level, .smooth] {
                    let top = operation == .smooth ? 5 : 4
                    let source = source(state, top: top, neighbors: operation == .smooth ? 3 : top)
                    let settings = TerrainBrushSettings(
                        operation: operation, amount: 1, targetY: 6, levelMode: .both, fill: nil, moveWithTerrain: moving)
                    let result = try TerrainBrush.build(
                        source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)], settings: settings, guide: nil, catalog: catalog,
                        anchor: .init(x: 1, y: top, z: 1))
                    XCTAssertEqual(result.columns, 1, "\(name) · \(operation) · moving \(moving)")
                    XCTAssertEqual(result.skipped, 0, name)
                    let value = try XCTUnwrap(result.value, name)
                    let origin = try XCTUnwrap(result.origin, name)
                    let target = operation == .raise ? top + 1 : operation == .level ? 6 : top - 1
                    let surface = BlockPosition(x: 1, y: target, z: 1)
                    let replacement = value.selection(at: origin).contains(surface) ? value.state(surface - origin) : nil
                    XCTAssertEqual(replacement ?? source.state(surface), state, name)
                    XCTAssertLessThan(origin.y + value.size.y, 12, "The upper layer must remain untouched: \(name)")
                }
            }
        }
    }

    func testIceSubsoilAndSnowCapKeepTheirExactStates() throws {
        let ice = try BlockCatalog.resolve("packed_ice")
        let snow = try BlockCatalog.resolve("snow_block")
        let source = source(ice, cap: snow)
        let result = try TerrainBrush.build(
            source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)],
            settings: .init(operation: .raise, amount: 2, targetY: 0, levelMode: .both, fill: nil), guide: nil,
            anchor: .init(x: 1, y: 4, z: 1))
        let value = try XCTUnwrap(result.value)
        let origin = try XCTUnwrap(result.origin)
        for y in 4...5 { XCTAssertEqual(value.state(BlockPosition(x: 1, y: y, z: 1) - origin), ice) }
        XCTAssertEqual(value.state(BlockPosition(x: 1, y: 6, z: 1) - origin), snow)
    }

    func testTerrainRayAndBrushAgreeForIceSnowBadlandsNetherAndEnd() async throws {
        let catalog = try BlockCatalog.shared.get()
        for name in ["packed_ice", "blue_ice", "snow_block", "snow[layers=8]", "red_terracotta", "warped_nylium", "end_stone"] {
            let state = try BlockCatalog.resolve(name)
            let source = source(state)
            var indices = [UInt16](repeating: 0, count: 4096)
            for y in 0..<16 {
                for z in 0..<3 {
                    for x in 0..<3 { indices[x + z * 16 + y * 256] = UInt16(source.indices[x + z * 3 + y * 9]) }
                }
            }
            let column = ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: source.dataVersion,
                sections: [0: SectionPage(y: 0, palette: source.palette, indices: indices)], sourceBytes: 0, fingerprint: 0)
            var ray = BlockRay(origin: SIMD3(1.5, 8, 1.5), direction: SIMD3(0, -1, 0))
            ray.terrain = true
            ray.terrainCatalog = .success(catalog)
            let hit = try await ray.pick { _ in column }
            XCTAssertEqual(hit, .init(x: 1, y: 4, z: 1), name)
            let result = try TerrainBrush.build(
                source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)],
                settings: .init(operation: .raise, amount: 1, targetY: 0, levelMode: .both, fill: nil), guide: nil, catalog: catalog, anchor: hit)
            XCTAssertEqual(result.columns, 1, name)
        }
    }

    func testPreparedSnowDefaultsAndTaggedMaterialsReachTheBrush() throws {
        let original = try BlockCatalog.shared.get()
        var blocks = original.blocks
        let definition = try XCTUnwrap(blocks["minecraft:snow"])
        blocks["minecraft:snow"] = .init(defaults: ["layers": "8"], properties: definition.properties)
        let catalog = BlockCatalog(version: original.version, dataVersion: original.dataVersion, blocks: blocks)
        let guide = ResourceGuide(entries: [
            .init(id: "example:glacier", name: "Glacier", kinds: ["block"], description: "", tags: ["minecraft:ice"], properties: [:])
        ])
        for state in [BlockState(name: "minecraft:snow", properties: [:]), BlockState(name: "example:glacier", properties: [:])] {
            let source = source(state)
            let result = try TerrainBrush.build(
                source, region: source.selection(at: .zero), footprint: [SIMD2(1, 1)],
                settings: .init(operation: .raise, amount: 1, targetY: 0, levelMode: .both, fill: nil), guide: guide, catalog: catalog,
                anchor: .init(x: 1, y: 4, z: 1))
            XCTAssertEqual(result.columns, 1, state.name)
        }
        for name in ["bedrock", "water", "lava", "oak_planks", "glass", "snow[layers=3]"] {
            XCTAssertFalse(TerrainBrush.isGround(try BlockCatalog.resolve(name), guide: guide, catalog: catalog), name)
        }
        XCTAssertFalse(TerrainBrush.isGround(.init(name: "example:stone", properties: [:]), guide: guide, catalog: catalog))
    }

    private func source(_ state: BlockState, cap: BlockState? = nil, top: Int = 4, neighbors: Int = 4) -> BlockClipboard {
        var indices = [UInt32](repeating: 0, count: 3 * 16 * 3)
        let palette: [BlockState] = cap.map { $0 != state ? [.air, state, $0] : [.air, state] } ?? [.air, state]
        let capIndex = UInt32(palette.count - 1)
        for z in 0..<3 {
            for x in 0..<3 {
                let height = x == 1 && z == 1 ? top : neighbors
                for y in 0...height { indices[x + z * 3 + y * 9] = y == height ? capIndex : 1 }
                for y in 12...14 { indices[x + z * 3 + y * 9] = 1 }
            }
        }
        return BlockClipboard(dataVersion: 3955, size: SIMD3(3, 16, 3), palette: palette, indices: indices, objects: [])
    }
}
