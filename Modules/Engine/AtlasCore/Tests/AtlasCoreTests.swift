import Assets
import AtlasCore
import Formats
import Foundation
import Minecraft
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class AtlasCoreTests: XCTestCase {
    private func material() -> MaterialLibrary {
        MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(200), 80, 30, 255] }),
                TexturePixels(name: "glass", rgba: (0..<256).flatMap { i in i % 2 == 0 ? [UInt8(30), 160, 230, 128] : [0, 0, 0, 0] }),
            ], layers: ["stone": 0, "glass": 1])
    }

    func testSignedTileAddressingAndBoundsRefuseOverflow() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let catalog = try AtlasCatalog.read(world: world, level: 2, side: 256)
        XCTAssertEqual(catalog.columns, 1)
        XCTAssertEqual(catalog.bounds, [0, 0, 15, 15])
        XCTAssertEqual(floorDiv(-1, 1024), -1)
        XCTAssertEqual(floorDiv(-1025, 1024), -2)
        XCTAssertThrowsError(try AtlasTileKey(x: Int.min, z: 0, level: 2, side: 256))
        XCTAssertThrowsError(try AtlasTileKey(x: 0, z: 0, level: 63, side: 256))
    }

    func testSurfaceKeepsOmittedDistinctFromKnownEmptyAndReadsNegativeY() throws {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        indices[1] = 2
        let column = ChunkColumn(
            address: .init(x: -1, z: -1), dataVersion: MinecraftTarget.dataVersion,
            sections: [-1: SectionPage(y: -1, palette: [.air, .omitted, .init(name: "minecraft:stone", properties: [:])], indices: indices)],
            sourceBytes: 0, fingerprint: 0)
        let surface = try AtlasSurfaceRaster(materials: material()).render(column)
        XCTAssertEqual(surface.known[0], 0)
        XCTAssertEqual(surface.known[1], 255)
        XCTAssertEqual(surface.heights[1], -16)
        XCTAssertEqual(surface.known[2], 255)
        XCTAssertEqual(surface.heights[2], .min)
        XCTAssertEqual(surface.colors[2], .zero)
    }

    func testNativeCutoutCompositionMatchesSummaryAndCache() throws {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        indices[256] = 2
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: MinecraftTarget.dataVersion,
            sections: [
                0: SectionPage(
                    y: 0,
                    palette: [
                        .air, .init(name: "minecraft:stone", properties: [:]),
                        .init(name: "minecraft:glass", properties: [:]),
                    ], indices: indices)
            ], sourceBytes: 0, fingerprint: 0)
        let raster = AtlasSurfaceRaster(materials: material())
        let summary = try raster.render(column)
        let repeated = try raster.render(column)
        let native = try raster.render(column, native: true)
        XCTAssertEqual(summary.colors, repeated.colors)
        XCTAssertGreaterThan(raster.patternHits, 0)
        XCTAssertEqual(summary.heights[0], 1)
        XCTAssertEqual(native.colors[0], summary.colors[0])
        let pixels = try XCTUnwrap(native.nativePixels)
        XCTAssertEqual(pixels[3], 255)
        XCTAssertEqual(pixels[7], 255)
        XCTAssertNotEqual(Array(pixels[0..<3]), Array(pixels[4..<7]))
    }

    func testReductionUsesLinearColorKnownWeightsAndPreservesEmpty() throws {
        let key = try AtlasTileKey(x: -1, z: -1, level: 2, side: 128)
        var surface = AtlasSurface()
        surface.known = Data(count: 256)
        surface.known[0] = 255
        surface.known[1] = 255
        surface.known[4] = 255
        surface.colors[0] = AtlasColor.linear(SIMD4(255, 0, 0, 255))
        surface.colors[1] = AtlasColor.linear(SIMD4(0, 0, 255, 255))
        surface.heights[0] = -5
        surface.heights[1] = 5
        var accumulator = AtlasTileAccumulator(key: key)
        try accumulator.add(surface, at: .init(x: -32, z: -32))
        let tile = accumulator.finish(sourceKey: "test", columns: 1)
        XCTAssertEqual(Array(tile.rgba[0..<4]), [188, 0, 188, 255])
        XCTAssertEqual(tile.known[0], 32)
        XCTAssertGreaterThan(tile.known[1], 0)
        XCTAssertEqual(tile.rgba[7], 0)
        XCTAssertEqual(tile.known[2], 0)
        XCTAssertEqual(tile.knownSourceCells, 3)
        XCTAssertEqual(tile.height(at: 0), 0)
    }

    func testPyramidMatchesDirectReductionWithUnequalKnownCoverage() throws {
        var surface = AtlasSurface()
        surface.known = Data(count: 256)
        for i in 0..<25 {
            surface.known[i] = 255
            surface.colors[i] = AtlasColor.linear(SIMD4(UInt8(i * 9), UInt8(255 - i * 7), 60, 255))
        }
        let childKey = try AtlasTileKey(x: -1, z: -1, level: 2, side: 128)
        let parentKey = try AtlasTileKey(x: -1, z: -1, level: 3, side: 128)
        let address = ColumnAddress(x: -32, z: -32)
        var child = AtlasTileAccumulator(key: childKey)
        var direct = AtlasTileAccumulator(key: parentKey)
        var pyramid = AtlasTileAccumulator(key: parentKey)
        try child.add(surface, at: address)
        try direct.add(surface, at: address)
        try pyramid.add(child.finish(sourceKey: "test", columns: 1))
        let expected = direct.finish(sourceKey: "test", columns: 1)
        let actual = pyramid.finish(sourceKey: "test", columns: 1)
        XCTAssertEqual(expected.known, actual.known)
        XCTAssertEqual(expected.weights, actual.weights)
        for i in expected.rgba.indices { XCTAssertLessThanOrEqual(abs(Int(expected.rgba[i]) - Int(actual.rgba[i])), 1) }
    }

    func testCacheRejectsCorruptionAndSourceMismatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try AtlasTileStore(directory: root.appendingPathComponent("cache"), sourceKey: "first", world: root.appendingPathComponent("world"))
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 128)
        let tile = AtlasTileAccumulator(key: key).finish(sourceKey: "first", columns: 0)
        try store.write(tile)
        XCTAssertNotNil(try store.read(key))
        XCTAssertThrowsError(try tile.validate(key: key, sourceKey: "second"))
        try Data([1, 2, 3]).write(to: store.file(key))
        XCTAssertThrowsError(try store.read(key))
        XCTAssertThrowsError(try AtlasTileStore(directory: root, sourceKey: "../world", world: root.appendingPathComponent("world")))
        let world = root.appendingPathComponent("world")
        let base = root.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: base.appendingPathComponent("linked"), withDestinationURL: world)
        XCTAssertThrowsError(try AtlasTileStore(directory: base, sourceKey: "linked", world: world))
    }

    func testCatalogQuarantinesBadRegionAndAcceptsEmptyRegion() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        try Data([1]).write(to: world.appendingPathComponent("region/r.-1.-1.mca"))
        try Data().write(to: world.appendingPathComponent("region/r.2.3.mca"))
        let catalog = try AtlasCatalog.read(world: world, level: 2, side: 128)
        XCTAssertEqual(catalog.columns, 1)
        XCTAssertEqual(catalog.emptyRegions, 1)
        XCTAssertEqual(catalog.issues.count, 1)
        XCTAssertTrue(catalog.issues[0].location.contains("r.-1.-1.mca"))
    }

    func testOutputCannotEnterWorldThroughSymlinkAndCancellationIsPropagated() throws {
        let world = try makeTestWorld()
        let link = world.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: link)
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: world)
        XCTAssertThrowsError(try AtlasPaths.requireOutside(link.appendingPathComponent("cache"), world: world))
        XCTAssertThrowsError(try AtlasCatalog.read(world: world, level: 2, side: 128, check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testBoundedBuilderAndWarmReusePreserveSource() async throws {
        let world = try makeTestWorld()
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: output)
        }
        let sourceFile = world.appendingPathComponent("region/r.0.0.mca")
        let before = try Data(contentsOf: sourceFile)
        let materials = material()
        let catalog = try AtlasCatalog.read(world: world, level: 2, side: 128)
        let store = try AtlasTileStore(directory: output, sourceKey: "fixture", world: world)
        let cold = try await AtlasBuilder.build(world: world, catalog: catalog, materials: materials, store: store, workers: 2, reuse: false)
        let warm = try await AtlasBuilder.build(world: world, catalog: catalog, materials: materials, store: store, workers: 2, reuse: true)
        XCTAssertEqual(cold.tiles.reduce(0) { $0 + $1.decoded }, 1)
        XCTAssertTrue(warm.tiles.allSatisfy(\.cached))
        XCTAssertEqual(warm.tiles.reduce(0) { $0 + $1.decoded }, 0)
        XCTAssertEqual(cold.tiles[0].knownSourceCells, 256)
        try Data([1, 2, 3]).write(to: store.file(cold.tiles[0].key))
        let recovered = try await AtlasBuilder.build(world: world, catalog: catalog, materials: materials, store: store, workers: 2, reuse: true)
        XCTAssertFalse(recovered.tiles[0].cached)
        XCTAssertEqual(recovered.tiles[0].decoded, 1)
        XCTAssertEqual(recovered.tiles[0].issues.first?.phase, "cache")
        XCTAssertEqual(try Data(contentsOf: sourceFile), before)
    }

    func testWarmReuseRebuildsAnIncompleteParentWhileKeepingItsCompleteChildren() async throws {
        let world = try makeTestWorld()
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: output)
        }
        let source = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
        var reader = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var fields) = try reader.read() else { return XCTFail("Terrain compound") }
        fields["xPos"] = .int(32)
        try AnvilWriter.write([ColumnAddress(x: 32, z: 0): try NBTWriter.encode(.compound(fields))], to: world.appendingPathComponent("region"))
        let catalog = try AtlasCatalog.read(world: world, level: 2, side: 128)
        let store = try AtlasTileStore(directory: output, sourceKey: "parent-completion", world: world)
        let materials = material()
        let cold = try await AtlasBuilder.build(world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: false)
        XCTAssertEqual(cold.tiles.count, 2)
        let parent = try XCTUnwrap(cold.parentTiles.first)
        let complete = try XCTUnwrap(store.read(parent.key))
        var partial = AtlasTileAccumulator(key: parent.key)
        try partial.add(XCTUnwrap(store.read(try XCTUnwrap(cold.tiles.first).key)))
        try store.write(partial.finish(sourceKey: store.sourceKey, columns: 1))
        let warm = try await AtlasBuilder.build(world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: true)
        XCTAssertTrue(warm.tiles.allSatisfy(\.cached))
        XCTAssertEqual(warm.tiles.reduce(0) { $0 + $1.decoded }, 0)
        XCTAssertFalse(try XCTUnwrap(warm.parentTiles.first).cached)
        let repaired = try XCTUnwrap(store.read(parent.key))
        XCTAssertEqual(repaired.columns, 2)
        XCTAssertEqual(repaired.knownSourceCells, 512)
        XCTAssertEqual(repaired.rgba, complete.rgba)
        XCTAssertEqual(repaired.known, complete.known)
    }

    func testSurfaceProjectionSkipsBuriedSectionsUsingTheExistingDecoder() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0, z: 0)
        let source = try XCTUnwrap(AnvilReader(world: world).source(address))
        var reader = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var root) = try reader.read(), let first = root["sections"]?.items.first,
            case .compound(var bottom) = first, case .compound(var air) = first
        else { return XCTFail("Missing fixture section") }
        bottom["Y"] = .byte(-1)
        air["Y"] = .byte(2)
        air["block_states"] = .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])])])
        root["sections"] = .list(type: 10, [.compound(bottom), first, .compound(air)])
        let input = ChunkSource(compression: 3, payload: try NBTWriter.encode(.compound(root)))
        let full = try AnvilReader.decode(input, address: address)
        let projected = try AtlasTerrainSource(input, address: address)
        let raster = AtlasSurfaceRaster(materials: material())
        let expected = try raster.render(full)
        let actual = try raster.render(projected)
        XCTAssertEqual(actual.colors, expected.colors)
        XCTAssertEqual(actual.heights, expected.heights)
        XCTAssertEqual(actual.known, expected.known)
        XCTAssertEqual(projected.decodedSections, 2)
        XCTAssertEqual(full.sections.count, 3)
    }

    func testWaterSurfaceDoesNotRepeatWhenTheBiomeChangesBelowIt() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        var lower = [UInt16](repeating: 0, count: 4096)
        var upper = lower
        var floor = lower
        lower[0] = 1
        floor[0] = 1
        upper[0] = 2
        for y in 1..<16 { lower[y * 256] = 2 }
        let palette: [BlockState] = [.air, stone, water]
        let topBiome = BiomePage(palette: ["test:top"], indices: .init(repeating: 0, count: 64))
        let bottomBiome = BiomePage(palette: ["test:bottom"], indices: .init(repeating: 0, count: 64))
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(160), 90, 35, 255] }),
                TexturePixels(name: "water_still", rgba: .init(repeating: 255, count: 1024)),
            ], layers: ["stone": 0, "water_still": 1, "water_flow": 1],
            biomes: BiomeColors(entries: [
                "test:top": .init(grass: .max, foliage: .max, water: 0xffff_0000),
                "test:bottom": .init(grass: .max, foliage: .max, water: 0xff00_00ff),
            ]))
        let deep = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: MinecraftTarget.dataVersion,
            sections: [0: .init(y: 0, palette: palette, indices: lower), 1: .init(y: 1, palette: palette, indices: upper)], sourceBytes: 0, fingerprint: 0,
            biomes: [0: bottomBiome, 1: topBiome])
        let shallow = ChunkColumn(
            address: deep.address, dataVersion: deep.dataVersion,
            sections: [0: .init(y: 0, palette: palette, indices: floor), 1: deep.sections[1]!], sourceBytes: 0, fingerprint: 0, biomes: deep.biomes)
        let raster = AtlasSurfaceRaster(materials: materials)
        XCTAssertEqual(try raster.render(deep).colors[0], try raster.render(shallow).colors[0])
    }

    func testUndergeneratedChunksWithoutSectionsAreNotReadErrors() throws {
        let root: NBT = .compound([
            "DataVersion": .int(Int32(MinecraftTarget.dataVersion)), "Status": .string("minecraft:structure_starts"),
            "xPos": .int(0), "zPos": .int(0),
        ])
        let source = ChunkSource(compression: 3, payload: try NBTWriter.encode(root))
        XCTAssertThrowsError(try AtlasTerrainSource(source, address: .init(x: 0, z: 0))) {
            guard case WorldError.notGenerated = $0 else { return XCTFail("Generation status must be preserved") }
        }
    }

    func testTransparentLayersSeparatedByAnAbsentSectionRemainSeparate() throws {
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        var upper = [UInt16](repeating: 0, count: 4096)
        var lower = upper
        upper[0] = 1
        lower[15 * 256] = 1
        let one = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: MinecraftTarget.dataVersion,
            sections: [0: .init(y: 0, palette: [.air, glass], indices: upper)], sourceBytes: 0, fingerprint: 0)
        let two = ChunkColumn(
            address: one.address, dataVersion: one.dataVersion,
            sections: [0: one.sections[0]!, -2: .init(y: -2, palette: [.air, glass], indices: lower)], sourceBytes: 0, fingerprint: 0)
        let raster = AtlasSurfaceRaster(materials: material())
        XCTAssertGreaterThan(try raster.render(two).colors[0].w, try raster.render(one).colors[0].w)
    }
}
