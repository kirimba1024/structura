import Assets
import Foundation
import Meshing
import Synchronization
import WorldModel
import XCTest

final class MeshingWorkTests: XCTestCase {
    private enum Stop: Error { case requested }

    private func column(at address: ColumnAddress) -> ChunkColumn {
        let palette: [BlockState] =
            [.air]
            + ["stone", "water", "oak_leaves", "lava"].map {
                BlockState(name: "minecraft:" + $0, properties: [:])
            }
        let sections = Dictionary(
            uniqueKeysWithValues: (-2...2).map { sy in
                let indices = (0..<4096).map { UInt16(abs($0 * 7 + sy + address.x + address.z) % palette.count) }
                return (sy, SectionPage(y: sy, palette: palette, indices: indices))
            })
        let light = SavedLightSection(sky: Data(repeating: 0xef, count: 2048), block: Data(repeating: 0x21, count: 2048))
        let biome = BiomePage(palette: ["minecraft:plains"], indices: Array(repeating: 0, count: 64))
        return ChunkColumn(
            address: address, dataVersion: 3955, sections: sections, sourceBytes: 128, fingerprint: 7,
            biomes: [-2: biome, -1: biome, 0: biome, 1: biome, 2: biome],
            light: [-3: light, -2: light, -1: light, 0: light, 1: light, 2: light, 3: light])
    }

    private var materials: MaterialLibrary {
        let colors = BiomeColors(entries: ["minecraft:plains": .init(grass: 0xff12_3456, foliage: 0xff23_4567, water: 0xff34_5678)])
        return MaterialLibrary(textures: [], layers: [:], biomes: colors)
    }

    private func values(_ quads: [TerrainQuad]) -> [[UInt32]] {
        quads.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] }
    }

    func testSelectedCellsMatchFullGeometryAcrossSectionChunkFluidAndLightBoundaries() {
        let address = ColumnAddress(x: -1, z: -2)
        let source = column(at: address)
        let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.map { ($0, column(at: $0)) })
        let full = TerrainMesher.build(source, neighbors: neighbors, materials: materials, merge: false)
        let cells = Set(
            [-17, -16, -1, 0, 15, 16, 31].flatMap { y in
                [0, 15].flatMap { z in [0, 15].map { x in BlockPosition(x: address.x * 16 + x, y: y, z: address.z * 16 + z) } }
            })
        let selected = TerrainMesher.build(source, neighbors: neighbors, materials: materials, cells: cells, merge: false)
        func belongs(_ quad: TerrainQuad) -> Bool {
            cells.contains(
                BlockPosition(
                    x: address.x * 16 + Int(quad.position & 255), y: Int(quad.position >> 8 & 65535) - 2048,
                    z: address.z * 16 + Int(quad.position >> 24)))
        }
        XCTAssertEqual(values(selected.opaque), values(full.opaque.filter(belongs)))
        XCTAssertEqual(values(selected.translucent), values(full.translucent.filter(belongs)))
        XCTAssertEqual(values(selected.overlays), values(full.overlays.filter(belongs)))
        XCTAssertTrue((selected.opaque + selected.translucent).contains { $0.savedLight != nil })
        XCTAssertFalse(selected.translucent.isEmpty)
        let merged = TerrainMesher.build(source, neighbors: neighbors, materials: materials, cells: cells)
        XCTAssertEqual(values(merged.opaque), values(QuadMerge.merge(selected.opaque)))
        XCTAssertEqual(values(merged.translucent), values(QuadMerge.merge(selected.translucent)))
    }

    func testSelectionInAnotherColumnOrMissingSectionProducesNoGeometry() {
        let source = column(at: .init(x: -1, z: -1))
        for cells: Set<BlockPosition> in [[], [.zero], [.init(x: -16, y: 1024, z: -16)]] {
            let packet = TerrainMesher.build(source, neighbors: [:], materials: materials, cells: cells)
            XCTAssertTrue(packet.opaque.isEmpty)
            XCTAssertTrue(packet.translucent.isEmpty)
            XCTAssertTrue(packet.overlays.isEmpty)
            XCTAssertEqual(packet.minimumY, 0)
            XCTAssertEqual(packet.maximumY, 1)
        }
    }

    func testSparseBlocksAtBatchEdgesRemainVisibleWithEitherPaletteOrder() {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        for palette in [[BlockState.air, stone], [stone, .air]] {
            for index in [0, 255, 256, 4095] {
                let airIndex = UInt16(palette.firstIndex(of: .air)!)
                let stoneIndex = UInt16(palette.firstIndex(of: stone)!)
                var indices = [UInt16](repeating: airIndex, count: 4096)
                indices[index] = stoneIndex
                let page = SectionPage(y: -1, palette: palette, indices: indices)
                let source = ChunkColumn(address: .init(x: -1, z: 2), dataVersion: 3955, sections: [-1: page], sourceBytes: 0, fingerprint: 0)
                let packet = TerrainMesher.build(source, neighbors: [:], materials: materials, merge: false)
                let y = -16 + (index >> 8)
                let position = UInt32(index & 15) | UInt32(y + 2048) << 8 | UInt32(index >> 4 & 15) << 24
                XCTAssertEqual(packet.opaque.count, 6)
                XCTAssertEqual(Set(packet.opaque.map(\.position)), [position])
                XCTAssertTrue(packet.translucent.isEmpty)
                XCTAssertTrue(packet.overlays.isEmpty)
                XCTAssertEqual(packet.minimumY, y)
                XCTAssertEqual(packet.maximumY, y + 1)
            }
        }
    }

    func testMergePreservesEncodedPositionAndDistinguishesMissingAndSavedLight() {
        let heights = [-2048, -17, -16, -1, 0, 15, 16, 2047, 2048, 63487]
        let input =
            [TerrainQuad(position: 255 << 24, surface: 6 << 16, tint: 0xff12_3456, shape: 0)]
            + heights.flatMap { y in
                (0..<6).flatMap { face in
                    [nil, UInt32(0), 0xabab_abab].map { light in
                        TerrainQuad(
                            position: 5 | UInt32(y + 2048) << 8 | 7 << 24, surface: UInt32(face) << 16,
                            tint: 0xff12_3456, shape: 0, light: light)
                    }
                }
            } + [TerrainQuad(position: 0, surface: 7 << 16, tint: 0xff12_3456, shape: 0)]
        let original = values(input)
        let expected = original.sorted { $0.lexicographicallyPrecedes($1) }
        XCTAssertEqual(values(QuadMerge.merge(input)).sorted { $0.lexicographicallyPrecedes($1) }, expected)
        XCTAssertEqual(values(input), original)
    }

    private func verifyCancellation(_ operation: (@Sendable () throws -> Void) throws -> Void) throws {
        let calls = Mutex(0)
        try operation { calls.withLock { $0 += 1 } }
        let total = calls.withLock { $0 }
        XCTAssertGreaterThan(total, 4)
        for threshold in Set([1, total / 3, total * 2 / 3, total]) {
            let progress = Mutex(0)
            XCTAssertThrowsError(
                try operation {
                    if progress.withLock({
                        $0 += 1
                        return $0 == threshold
                    }) {
                        throw Stop.requested
                    }
                }
            ) { XCTAssertTrue($0 is Stop) }
        }
    }

    func testCancellationReachesPalettePreparationMeshingMergeAndWeather() throws {
        let source = column(at: .init(x: 0, z: 0))
        let materials = materials
        try verifyCancellation { _ = try TerrainMesher.build(source, neighbors: [:], materials: materials, check: $0) }
        let packet = TerrainMesher.build(source, neighbors: [:], materials: materials, merge: false)
        try verifyCancellation { _ = try QuadMerge.merge(packet.opaque + packet.translucent, check: $0) }
        var atmosphere = AtmosphereResources()
        atmosphere.biomes["minecraft:plains"] = BiomeAtmosphere(temperature: 0.8, precipitation: true)
        let rainy = MaterialLibrary(textures: [], layers: [:], atmosphere: atmosphere)
        try verifyCancellation { _ = try WeatherColumns.build(source, materials: rainy, check: $0) }
    }

    func testCancellationReachesObjectSectionsAndEntities() throws {
        let atlas = ObjectAtlas(width: 1, height: 1, pixels: [255, 255, 255, 255], tiles: [:])
        let library = ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data(), version: "1.21.1", creatures: [:],
            models: [:], blocks: [:], bakedBlocks: [:], properties: [:])
        var source = column(at: .init(x: 0, z: 0))
        source.entities = try WorldEntity.read(
            .list(
                type: 10,
                (0..<32).map { index in
                    .compound(["id": .string("example:creature"), "Pos": .list(type: 6, [.double(0.5), .double(Double(index)), .double(0.5)])])
                }))
        let input = source
        let packet = TerrainMesher.build(input, neighbors: [:], materials: materials)
        try verifyCancellation { _ = try ObjectMesher(library: library).attach(to: packet, column: input, check: $0) }
    }
}
