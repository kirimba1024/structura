import Assets
import Meshing
import RenderStyle
import WorldModel
import XCTest

final class SavedLightingMeshTests: XCTestCase {
    func testBlockPreviewPreservesSavedZeroAndKeepsUnknownLightSeparate() throws {
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let address = point.column
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        let page = SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        var column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 1, fingerprint: 0,
            light: [0: SavedLightSection(sky: Data(repeating: 0, count: 2048), block: Data(repeating: 0, count: 2048))])
        let saved = try PreviewBlocks.build(changed: [point], columns: [address: column], origin: point, materials: materials, check: {})
        XCTAssertEqual(saved.vertices.count, 36)
        XCTAssertTrue(saved.vertices.allSatisfy { RenderPreviewHasLight(UInt32($0.position.w)) != 0 && RenderPreviewLightSample(UInt32($0.texture.w)) == 0 })
        column.light = nil
        let unknown = try PreviewBlocks.build(changed: [point], columns: [address: column], origin: point, materials: materials, check: {})
        XCTAssertEqual(unknown.vertices.count, saved.vertices.count)
        XCTAssertTrue(unknown.vertices.allSatisfy { RenderPreviewHasLight(UInt32($0.position.w)) == 0 })
        XCTAssertEqual(saved.vertices.map(\.color), unknown.vertices.map(\.color))
    }

    func testClippedLightUVMatchesTerrainForEverySideAndCornerPermutation() throws {
        for face: UInt32 in 0..<6 {
            for reverse in [false, true] {
                for ambient: UInt32 in [0, 3 << RenderAmbientShift, 3 << (RenderAmbientShift + RenderAmbientBits)] {
                    for bounds: [UInt32] in [[1, 13, 2, 15], [0, 16, 0, 8], [4, 16, 3, 16]] {
                        let shape = RenderPackFaceClip(bounds[0], bounds[1], bounds[2], bounds[3])
                        let surface = face << RenderTerrainFaceShift | ambient | (reverse ? RenderTerrainBackFace : 0)
                        let quad = TerrainQuad(position: RenderPackPosition(15, -1, 15), surface: surface, tint: .max, shape: shape, light: 0x7ff0_8000)
                        let unpacked = try SurfaceMesh.unpack(quad, offset: SIMD3(-32, 16, -16), models: [])
                        let coordinates = [SIMD2(bounds[0], bounds[2]), SIMD2(bounds[1], bounds[2]), SIMD2(bounds[1], bounds[3]), SIMD2(bounds[0], bounds[3])]
                        for index: UInt32 in 0..<4 {
                            let corner = Int(RenderTerrainCorner(quad.surface, index))
                            let value = coordinates[corner]
                            let expected = SIMD2(Float(value.x) / 16, Float(value.y) / 16)
                            XCTAssertEqual(RenderFaceClipLightUV(shape, UInt32(corner)), expected)
                            XCTAssertEqual(RenderPreviewClippedLightUV(unpacked.uv[Int(index)]), expected)
                        }
                    }
                }
            }
        }
    }

    func testSharedFaceCornersKeepTheSameSavedLightBesideAnOpaqueStep() throws {
        let center = (SectionHalo.side / 2) * (1 + SectionHalo.side + SectionHalo.layer)
        for face in 0..<6 {
            let axis = face / 2
            let tangents = axis == 0 ? [1, 2] : axis == 1 ? [0, 2] : [0, 1]
            let step = SectionHalo.strides[tangents[0]]
            let normal = SectionHalo.neighbors[face]
            var offset = SIMD3<Float>.zero
            offset[tangents[0]] = 1
            let points = ModelGeometry.points(face, lo: .zero, hi: SIMD3(repeating: 1))
            for level: UInt16 in [0xf0, 0x0f, 0x8a, 0] {
                var light = [UInt16](repeating: level | 256, count: SectionHalo.cells)
                var halo = [UInt32](repeating: 0, count: SectionHalo.cells)
                for index in [center, center + step, center + normal + SectionHalo.strides[tangents[1]]] {
                    light[index] = 256
                    halo[index] = 1
                }
                let first = try XCTUnwrap(TerrainLighting.packed(face: face, center: center, light: light, halo: halo, solid: [false, true]))
                let second = try XCTUnwrap(TerrainLighting.packed(face: face, center: center + step, light: light, halo: halo, solid: [false, true]))
                let firstAO = AmbientOcclusion.packed(face: face, center: center, halo: halo, solid: [false, true])
                let secondAO = AmbientOcclusion.packed(face: face, center: center + step, halo: halo, solid: [false, true])
                var shared = 0
                for (a, point) in points.enumerated() {
                    guard let b = points.firstIndex(where: { $0 + offset == point }) else { continue }
                    shared += 1
                    XCTAssertEqual(first >> (a * 8) & 255, second >> (b * 8) & 255, "face \(face), corner \(point), level \(level)")
                    XCTAssertEqual(first >> (a * 8) & 255, UInt32(level))
                    XCTAssertEqual(AmbientOcclusion.factor(firstAO, corner: a), AmbientOcclusion.factor(secondAO, corner: b))
                }
                XCTAssertEqual(shared, 2)
            }
        }
    }

    func testMissingSavedLightMetadataDistinguishesWorldChunksFromStandaloneStructures() {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[8 + 8 * 16 + 8 * 256] = 1
        let page = SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)
        var column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 1, fingerprint: 0)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let missing = TerrainMesher.build(column, neighbors: [:], materials: materials)
        XCTAssertFalse(missing.opaque.isEmpty)
        XCTAssertTrue(missing.missingSavedLight)
        column.light = [0: SavedLightSection(sky: Data(repeating: 0xff, count: 2048), block: Data(repeating: 0, count: 2048))]
        let saved = TerrainMesher.build(column, neighbors: [:], materials: materials)
        XCTAssertFalse(saved.missingSavedLight)
        XCTAssertTrue(saved.opaque.allSatisfy { $0.savedLight != nil })
        let structure = ChunkColumn(address: column.address, dataVersion: column.dataVersion, sections: column.sections, sourceBytes: 0, fingerprint: 0)
        XCTAssertFalse(TerrainMesher.build(structure, neighbors: [:], materials: materials).missingSavedLight)
    }

    func testGreedyFacesMergeOnlyWhenAllFourSavedLightValuesMatch() {
        func quad(_ x: UInt32, _ light: UInt32?) -> TerrainQuad {
            TerrainQuad(position: x | 2048 << 8, surface: 3 << 16, tint: .max, shape: 0, light: light)
        }
        XCTAssertEqual(QuadMerge.merge([quad(0, 0xf0f0_f0f0), quad(1, 0xf0f0_f0f0)]).count, 1)
        XCTAssertEqual(QuadMerge.merge([quad(0, 0xf0f0_f0f0), quad(1, 0xe0e0_e0e0)]).count, 2)
        XCTAssertEqual(QuadMerge.merge([quad(0, 0xf0e0_d0c0), quad(1, 0xf0e0_d0c0)]).count, 2)
        XCTAssertEqual(QuadMerge.merge([quad(0, nil), quad(1, 0)]).count, 2)
        XCTAssertEqual(quad(0, 0x1234_5678).reversed.savedLight, 0x1234_5678)
    }

    func testBoundaryFacesReadSavedNeighborLightAcrossNegativeChunksAndSections() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let address = ColumnAddress(x: -1, z: -1)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[15 + 8 * 16 + 15 * 256] = 1
        let page = SectionPage(y: -1, palette: [.air, stone], indices: indices)
        let dark = SavedLightSection(sky: Data(repeating: 0, count: 2048), block: Data(repeating: 0, count: 2048))
        let bright = SavedLightSection(sky: Data(repeating: 0xff, count: 2048), block: Data(repeating: 0xaa, count: 2048))
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [-1: page], sourceBytes: 0, fingerprint: 0, light: [-1: dark, 0: bright])
        let neighbor = ChunkColumn(
            address: address.offset(1, 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, light: [-1: bright, 0: bright])
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let packet = TerrainMesher.build(column, neighbors: [neighbor.address: neighbor], materials: materials, merge: false)
        let east = try XCTUnwrap(packet.opaque.first { $0.surface >> 16 & 7 == 1 })
        let up = try XCTUnwrap(packet.opaque.first { $0.surface >> 16 & 7 == 3 })
        XCTAssertEqual(east.savedLight, 0xfafa_fafa)
        XCTAssertNotNil(up.savedLight)
        XCTAssertGreaterThan(up.light & 255, 0)
        XCTAssertEqual(MemoryLayout<TerrainQuad>.stride, 20)
    }

    func testUnknownNeighborLightIsNotReplacedWithTheOpaqueBlocksSavedZero() {
        let center = 9 + 9 * 18 + 9 * 324
        var light = [UInt16](repeating: 0, count: 18 * 18 * 18)
        let halo = [UInt32](repeating: 0, count: 18 * 18 * 18)
        light[center] = 256
        XCTAssertNil(TerrainLighting.packed(face: 1, center: center, light: light, halo: halo, solid: [false]))
        XCTAssertEqual(TerrainLighting.packed(face: 1, center: center, light: light, halo: halo, solid: [false], boundary: false), 0)
        light[center + 1] = 256
        XCTAssertEqual(TerrainLighting.packed(face: 1, center: center, light: light, halo: halo, solid: [false]), 0)
    }

    func testPrecipitationUsesTheSavedRoofAndBiomeAndSkipsDryAndUnknownBiomes() {
        let address = ColumnAddress(x: 0, z: 0)
        let biome = BiomePage(palette: ["minecraft:plains"], indices: Array(repeating: 0, count: 64))
        var resources = AtmosphereResources()
        resources.biomes["minecraft:plains"] = BiomeAtmosphere(temperature: 0.8, precipitation: true)
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0], atmosphere: resources)
        var column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, biomes: [4: biome],
            motionBlocking: Array(repeating: 70, count: 256))
        let rain = WeatherColumns.build(column, materials: materials)
        XCTAssertEqual(rain.count, 256)
        XCTAssertTrue(rain.allSatisfy { $0.height == 70 && $0.temperature == 0.8 })
        column.biomes = [4: BiomePage(palette: ["mod:unknown"], indices: Array(repeating: 0, count: 64))]
        XCTAssertTrue(WeatherColumns.build(column, materials: materials).isEmpty)
        column.biomes = nil
        XCTAssertTrue(WeatherColumns.build(column, materials: materials).isEmpty)
    }
}
