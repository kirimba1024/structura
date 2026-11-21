import Foundation
import MapsCore
import Meshing
import Synchronization
import WorldModel
import XCTest

final class MapRasterAssemblyTests: XCTestCase {
    func testAdjacentPatchesCoalesceWithoutBridgingUnchangedTiles() throws {
        func rect(_ x: Int, _ y: Int, width: Int = 16, height: Int = 16) -> MapPixelRect {
            MapPixelRect(x: x, y: y, width: width, height: height)
        }
        let cases: [([MapPixelRect], [MapPixelRect])] = [
            ([rect(16, 16), rect(48, 48), rect(0, 0), rect(0, 16), rect(16, 0)], [rect(0, 0, width: 32, height: 32), rect(48, 48)]),
            ([rect(0, 16), rect(16, 0), rect(0, 0)], [rect(0, 0, width: 32), rect(0, 16)]),
            ([rect(16, 32), rect(0, 0), rect(0, 32), rect(16, 0)], [rect(0, 0, width: 32), rect(0, 32, width: 32)]),
        ]
        for (regions, expected) in cases {
            let before = Data(count: 64 * 64)
            var pixels = before
            for region in regions {
                for y in region.y..<region.y + region.height {
                    for x in region.x..<region.x + region.width { pixels[x + y * 64] = 7 }
                }
            }
            let patches = try MapRasterChanges.patches(
                pixels, previous: before, size: SIMD2(64, 64), bytesPerPixel: 1, tileSize: 16, tileOffset: .zero, regions: regions, check: {})
            XCTAssertEqual(patches.map(\.rect), expected)
            XCTAssertEqual(patches.reduce(0) { $0 + $1.pixels.count }, regions.reduce(0) { $0 + $1.width * $1.height })
            var restored = before
            for patch in patches {
                for y in 0..<patch.rect.height {
                    let target = patch.rect.x + (patch.rect.y + y) * 64
                    let start = y * patch.rect.width
                    restored.replaceSubrange(target..<target + patch.rect.width, with: patch.pixels[start..<start + patch.rect.width])
                }
            }
            XCTAssertEqual(restored, pixels)
        }
    }

    func testColorOnlyChangesKeepUnchangedDepthHeightAndKnowledgeStorage() throws {
        let (geometry, parts) = fixture(direction: .top, mode: .surface)
        let seed = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
        var changed = parts
        changed[0].1 = product(changed[0].0, color: 180)
        let result = try MapRasterAssembly.build(changed, geometry: geometry, previous: seed, check: {})
        XCTAssertNotEqual(result.raster.pixels, seed.raster.pixels)
        seed.raster.depths.withUnsafeBufferPointer { original in
            result.raster.depths.withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress) }
        }
        seed.raster.terrainHeights?.withUnsafeBufferPointer { original in
            result.raster.terrainHeights?.withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress) }
        }
        seed.raster.known?.withUnsafeBytes { original in
            result.raster.known?.withUnsafeBytes { XCTAssertEqual($0.baseAddress, original.baseAddress) }
        }
        XCTAssertNil(result.raster.unknownDepths)
    }

    func testClippedHeightRowsAndShortHeightSourcesPreserveTheirExactCells() throws {
        let geometry = MapGeometry(bounds: BlockSelection(.init(x: 8, y: 0, z: 8), .init(x: 23, y: 15, z: 23)), projection: .top, mode: .surface, plane: 0)
        let part = MapGeometry(bounds: BlockSelection(.zero, .init(x: 31, y: 15, z: 31)), projection: .top, mode: .surface, plane: 0)
        let count = part.width * part.height
        func product(_ heights: [Int32]) -> MapRasterProduct {
            MapRasterProduct(
                raster: ProjectedMap(
                    pixels: Data(count: count * 4), depths: Array(repeating: 0, count: count), known: Data(repeating: 255, count: count),
                    terrainHeights: heights),
                textures: nil)
        }
        let seed = try MapRasterAssembly.build([(part, product(Array(repeating: 3, count: count)))], geometry: geometry, check: {})
        for length in [count, 300] {
            let values = (0..<length).map { Int32($0 + 100) }
            let actual = try MapRasterAssembly.build([(part, product(values))], geometry: geometry, previous: seed, check: {})
            let expected = (0..<geometry.width * geometry.height).map { index -> Int32 in
                let point = geometry.position(x: index % geometry.width, y: index / geometry.width, depth: 0)
                let coordinate = part.coordinate(point)
                let source = coordinate.x + coordinate.y * part.width
                return values.indices.contains(source) ? values[source] : 3
            }
            XCTAssertEqual(actual.raster.terrainHeights, expected)
            XCTAssertEqual(seed.raster.terrainHeights, Array(repeating: 3, count: geometry.width * geometry.height))
            XCTAssertEqual(actual.raster.depths, seed.raster.depths)
            XCTAssertEqual(actual.raster.known, seed.raster.known)
        }
    }

    func testLocalAssemblyPreservesAndClearsUnknownDepthIntervals() throws {
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            let (geometry, parts) = fixture(direction: direction, mode: .projection)
            let seed = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
            var changed = parts
            let original = parts[0].1
            let uncertainty = [SIMD2<Int32>](repeating: SIMD2(2, 5), count: original.raster.depths.count)
            changed[0].1 = MapRasterProduct(
                raster: ProjectedMap(
                    pixels: original.raster.pixels, depths: original.raster.depths,
                    known: Data(repeating: 0, count: uncertainty.count), unknownDepths: uncertainty, terrainHeights: original.raster.terrainHeights),
                textures: original.textures)
            let updated = try MapRasterAssembly.build(changed, geometry: geometry, previous: seed, check: {})
            let full = try MapRasterAssembly.build(changed, geometry: geometry, check: {})
            XCTAssertEqual(updated.raster.unknownDepths, full.raster.unknownDepths)
            XCTAssertTrue(updated.raster.unknownDepths?.contains(SIMD2(2, 5)) == true)
            let rect = try XCTUnwrap(updated.layout?.tiles[0].rect)
            XCTAssertNil(
                frame(updated, geometry: geometry).exactPosition(
                    x: (Double(rect.x) + 0.5) / Double(geometry.width), z: (Double(rect.y) + 0.5) / Double(geometry.height)))
            let restored = try MapRasterAssembly.build(parts, geometry: geometry, previous: updated, check: {})
            XCTAssertNil(restored.raster.unknownDepths)
            XCTAssertEqual(restored.raster.pixels, seed.raster.pixels)
            XCTAssertEqual(restored.raster.known, seed.raster.known)
        }
    }

    func testMeasureLocalAssemblyAndUploadComparedWithFullRaster() throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE"] == "1" else { throw XCTSkip("Explicit map assembly measurement") }
        let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 1023, y: 15, z: 1023)), projection: .top, mode: .surface, plane: 0)
        var parts: [(MapGeometry, MapRasterProduct)] = []
        for z in 0..<64 {
            for x in 0..<64 {
                let lower = BlockPosition(x: x * 16, y: 0, z: z * 16)
                let part = MapGeometry(bounds: BlockSelection(lower, lower + SIMD3(15, 15, 15)), projection: .top, mode: .surface, plane: 0)
                parts.append((part, product(part, color: 40)))
            }
        }
        var seed = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
        var state = MapTextureState()
        _ = try state.update(frame(seed, geometry: geometry))
        var samples: [[String: Any]] = []
        for index in 0..<8 {
            parts[0].1 = product(parts[0].0, color: index % 2 == 0 ? 80 : 40)
            let start = ProcessInfo.processInfo.systemUptime
            let full = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
            let fullEnd = ProcessInfo.processInfo.systemUptime
            let incremental = try MapRasterAssembly.build(parts, geometry: geometry, previous: seed, check: {})
            let partialEnd = ProcessInfo.processInfo.systemUptime
            let update = try state.update(frame(incremental, geometry: geometry))
            let uploadEnd = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(incremental.raster.pixels, full.raster.pixels)
            XCTAssertEqual(incremental.raster.depths, full.raster.depths)
            XCTAssertEqual(texturePixels(incremental), texturePixels(full))
            samples.append([
                "full_ms": (fullEnd - start) * 1000, "local_ms": (partialEnd - fullEnd) * 1000,
                "upload_preparation_ms": (uploadEnd - partialEnd) * 1000, "upload_bytes": update.byteCount,
            ])
            seed = incremental
        }
        let data = try JSONSerialization.data(withJSONObject: samples, options: [.sortedKeys])
        print("MAP_ASSEMBLY_MEASUREMENTS=" + String(decoding: data, as: UTF8.self))
    }

    func testLocalTileAssemblyMatchesFullResultForEveryDirectionAndMode() throws {
        for direction in OrthographicProjection.allCases {
            for mode in [MapMode.surface, .projection, .slice] {
                let (geometry, parts) = fixture(direction: direction, mode: mode)
                let first = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
                let reused = try MapRasterAssembly.build(parts, geometry: geometry, previous: first, check: {})
                XCTAssertEqual(reused.identity, first.identity)
                var changed = parts
                changed[0].1 = product(changed[0].0, color: 180, known: 0)
                let incremental = try MapRasterAssembly.build(changed, geometry: geometry, previous: first, check: {})
                let full = try MapRasterAssembly.build(changed, geometry: geometry, check: {})
                XCTAssertEqual(incremental.raster.pixels, full.raster.pixels)
                XCTAssertEqual(incremental.raster.depths, full.raster.depths)
                XCTAssertEqual(incremental.raster.known, full.raster.known)
                XCTAssertEqual(incremental.raster.terrainHeights, full.raster.terrainHeights)
                XCTAssertEqual(texturePixels(incremental), texturePixels(full))
                var state = MapTextureState()
                _ = try state.update(frame(first, geometry: geometry))
                let upload = try state.update(frame(incremental, geometry: geometry))
                XCTAssertEqual(upload.colors.count, 1)
                XCTAssertEqual(upload.colors[0].rect, incremental.layout?.tiles[0].rect)
                XCTAssertEqual(upload.colors[0].pixels.count, 16 * 16 * 4)
                XCTAssertEqual(upload.indices.count, 1)
                XCTAssertEqual(upload.atlas.count, 1)
                XCTAssertEqual(upload.byteCount, 16 * 16 * 6 + 1024)
                XCTAssertEqual(try state.update(frame(incremental, geometry: geometry)).byteCount, 0)
                let originalFrame = frame(first, geometry: geometry)
                let updatedFrame = frame(incremental, geometry: geometry)
                let rect = try XCTUnwrap(incremental.layout?.tiles[0].rect)
                let x = (Double(rect.x) + 0.5) / Double(geometry.width)
                let y = (Double(rect.y) + 0.5) / Double(geometry.height)
                XCTAssertNotNil(originalFrame.exactPosition(x: x, z: y))
                XCTAssertNil(updatedFrame.exactPosition(x: x, z: y))
                XCTAssertFalse(updatedFrame.containsTerrain(x: x, z: y))
            }
        }
    }

    func testPanAndChangedTileCoverageFallBackToCompleteAssembly() throws {
        let (geometry, parts) = fixture(direction: .top, mode: .surface)
        let seed = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
        let shifted = BlockSelection(geometry.bounds.lower + SIMD3(1, 0, 0), geometry.bounds.upper + SIMD3(1, 0, 0))
        let panned = MapGeometry(bounds: shifted, projection: .top, mode: .surface, plane: 0)
        for (next, tiles) in [(panned, parts), (geometry, Array(parts.dropFirst()))] {
            let actual = try MapRasterAssembly.build(tiles, geometry: next, previous: seed, check: {})
            let expected = try MapRasterAssembly.build(tiles, geometry: next, check: {})
            XCTAssertEqual(actual.raster.pixels, expected.raster.pixels)
            XCTAssertEqual(actual.raster.known, expected.raster.known)
            XCTAssertEqual(actual.raster.depths, expected.raster.depths)
        }
    }

    func testMissingHeightDataClearsTheOldTileAndCancelledReuseDoesNotSucceed() throws {
        let (geometry, parts) = fixture(direction: .top, mode: .surface)
        let seed = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
        var changed = parts
        let old = parts[0].1
        changed[0].1 = MapRasterProduct(
            raster: ProjectedMap(pixels: old.raster.pixels, depths: old.raster.depths, known: old.raster.known), textures: old.textures)
        let incremental = try MapRasterAssembly.build(changed, geometry: geometry, previous: seed, check: {})
        let full = try MapRasterAssembly.build(changed, geometry: geometry, check: {})
        XCTAssertEqual(incremental.raster.terrainHeights, full.raster.terrainHeights)
        XCTAssertThrowsError(try MapRasterAssembly.build(parts, geometry: geometry, previous: seed, check: { throw CancellationError() }))
    }

    func testDerivedPixelsInvalidateTileVersionsAndCancellationKeepsTheSeed() throws {
        let (geometry, parts) = fixture(direction: .top, mode: .surface)
        let seed = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
        var source = frame(seed, geometry: geometry)
        XCTAssertNotNil(source.rasterLayout)
        source.pixels[0] = 255
        XCTAssertNil(source.rasterLayout)
        let checks = Mutex(0)
        var changed = parts
        changed[0].1 = product(changed[0].0, color: 180)
        XCTAssertThrowsError(
            try MapRasterAssembly.build(changed, geometry: geometry, previous: seed) {
                if checks.withLock({
                    $0 += 1
                    return $0 == 2
                }) {
                    throw CancellationError()
                }
            })
        XCTAssertEqual(seed.raster.pixels, try MapRasterAssembly.build(parts, geometry: geometry, check: {}).raster.pixels)
    }

    private func fixture(direction: OrthographicProjection, mode: MapMode) -> (MapGeometry, [(MapGeometry, MapRasterProduct)]) {
        var high = SIMD3(repeating: 15)
        high[direction.horizontalAxis] = 31
        let bounds = BlockSelection(.zero, .zero + high)
        let geometry = MapGeometry(bounds: bounds, projection: direction, mode: mode, plane: 0)
        let parts = (0..<2).map { index in
            var low = SIMD3<Int>.zero
            var high = high
            low[direction.horizontalAxis] = index * 16
            high[direction.horizontalAxis] = index * 16 + 15
            let part = MapGeometry(bounds: BlockSelection(.zero + low, .zero + high), projection: direction, mode: mode, plane: 0)
            return (part, product(part, color: UInt8(40 + index * 40)))
        }
        return (geometry, parts)
    }

    private func product(_ geometry: MapGeometry, color: UInt8, known: UInt8 = 255) -> MapRasterProduct {
        let count = geometry.width * geometry.height
        let tile = RasterImage(width: 16, height: 16, pixels: (0..<256).flatMap { _ in [color, 20, 30, 255] })
        return MapRasterProduct(
            raster: ProjectedMap(
                pixels: Data((0..<count).flatMap { _ in [color, 20, 30, 255] }), depths: Array(repeating: 0, count: count),
                known: Data(repeating: known, count: count), terrainHeights: Array(repeating: 3, count: count)),
            textures: MapTextureGrid(indices: Array(repeating: 1, count: count), tiles: [tile]))
    }

    private func frame(_ product: MapRasterProduct, geometry: MapGeometry) -> MapFrame {
        var result = MapFrame(
            origin: geometry.bounds.lower.column, width: geometry.width, pixels: product.raster.pixels, loaded: 2, total: 2,
            geometry: geometry, depths: product.raster.depths, textures: product.textures, known: product.raster.known)
        result.rasterLayout = product.layout
        return result
    }

    private func texturePixels(_ product: MapRasterProduct) -> [UInt8] {
        guard let textures = product.textures else { return [] }
        return textures.indices.map { $0 == 0 ? 0 : textures.tiles[Int($0) - 1].pixels[0] }
    }
}
