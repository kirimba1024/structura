import Assets
import Document
import MapsCore
import Meshing
import Metal
import Streaming
import TestSupport
import WorldModel
import XCTest

@testable import Maps

@MainActor final class MapTileDependencyTests: XCTestCase {
    func testClippedTilesReuseUnreadSectionsAndRefreshVisibleEditsThroughGPU() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let bounds = BlockSelection(.init(x: -16, y: -32, z: -16), .init(x: 31, y: 31, z: 31))
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let gold = BlockState(name: "minecraft:gold_block", properties: [:])
        let columns = Dictionary(
            uniqueKeysWithValues: bounds.columns.enumerated().compactMap { index, address -> (ColumnAddress, ChunkColumn)? in
                guard address != ColumnAddress(x: -1, z: -1) else { return nil }
                let sections = Dictionary(
                    uniqueKeysWithValues: (-2...1).map { y in
                        (y, SectionPage(y: y, palette: [stone], indices: Array(repeating: 0, count: 4096)))
                    })
                return (address, ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: UInt32(index + 1)))
            })
        for direction in OrthographicProjection.allCases {
            for mode in [MapMode.slice, .projection] {
                let geometry = MapGeometry(bounds: bounds, projection: direction, mode: mode, plane: 0, startsAtPlane: mode == .projection)
                let cache = MapRasterCache()
                let surfaces = MapSurfaceCache()
                let tiles = MapTileCache()
                let renderer = try MapMetalRenderer(device: device)
                var view = DocumentView()
                func build() throws -> MapRasterProduct {
                    let prepared = columns.mapValues { view.column($0) }
                    let plan = try cache.prepare(geometry, fingerprints: columns.mapValues(\.fingerprint), view: view, materials: materials, check: {})
                    let product = try cache.build(
                        geometry, columns: prepared.filter { plan.neededColumns.contains($0.key) }, view: view, materials: materials,
                        fingerprints: columns.mapValues(\.fingerprint), plan: plan, tiles: tiles, check: {})
                    _ = try assertFresh(product, geometry: geometry, columns: prepared, materials: materials, renderer: renderer)
                    if direction.depthAxis == 1 {
                        let surface = try surfaces.build(geometry, columns: prepared, view: view, materials: materials, check: {})
                        XCTAssertEqual(surface.pixels, product.raster.pixels)
                        XCTAssertEqual(surface.depths, product.raster.depths)
                        XCTAssertEqual(surface.known, product.raster.known)
                    }
                    return product
                }
                let first = try build()
                let initialBuilds = cache.statistics.builds
                let initialSurfaceBuilds = surfaces.statistics.builds
                var point = SIMD3<Int>.zero
                point[direction.depthAxis] = mode == .slice || direction.reverseDepth ? 16 : -16
                let outside = change(at: BlockPosition(x: point.x, y: point.y, z: point.z), to: gold)
                try view.apply([outside], forward: true)
                let plan = try cache.prepare(geometry, fingerprints: columns.mapValues(\.fingerprint), view: view, materials: materials, check: {})
                XCTAssertTrue(plan.neededColumns.isEmpty)
                let unchanged = try build()
                XCTAssertEqual(unchanged.identity, first.identity)
                XCTAssertEqual(renderer.lastUploadBytes, 0)
                XCTAssertEqual(cache.statistics.builds, initialBuilds)
                XCTAssertEqual(surfaces.statistics.builds, initialSurfaceBuilds)

                let visible = change(at: .zero, to: gold)
                try view.apply([visible], forward: true)
                let edited = try build()
                XCTAssertNotEqual(edited.raster.pixels, first.raster.pixels)
                XCTAssertEqual(cache.statistics.builds, initialBuilds + 1)
                if direction.depthAxis == 1 { XCTAssertEqual(surfaces.statistics.builds, initialSurfaceBuilds + 1) }
                try view.apply([visible], forward: false)
                XCTAssertEqual(try build().raster.pixels, first.raster.pixels)
                try view.apply([visible], forward: true)
                XCTAssertEqual(try build().raster.pixels, edited.raster.pixels)
                XCTAssertEqual(cache.statistics.builds, initialBuilds + 1)
            }
        }
    }

    func testSideFluidTracksItsImmediateUpperCellWithoutTheWholeNextSection() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            for mode in [MapMode.slice, .projection] {
                for top in [7, 15] {
                    let bounds = BlockSelection(.init(x: -16, y: 0, z: -16), .init(x: 31, y: top, z: 31))
                    let geometry = MapGeometry(bounds: bounds, projection: direction, mode: mode, plane: 0, startsAtPlane: mode == .projection)
                    let point = BlockPosition(x: 0, y: top, z: 0)
                    let columns = Dictionary(
                        uniqueKeysWithValues: bounds.columns.enumerated().map { index, address in
                            var indices = [UInt16](repeating: 0, count: 4096)
                            if address == point.column { indices[point.index] = 1 }
                            let page = SectionPage(y: 0, palette: [.air, water], indices: indices)
                            return (
                                address, ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: UInt32(index + 1))
                            )
                        })
                    let cache = MapRasterCache()
                    let tiles = MapTileCache()
                    let renderer = try MapMetalRenderer(device: device)
                    var view = DocumentView()
                    func build() throws -> (MapRasterProduct, [UInt8]) {
                        let prepared = columns.mapValues { view.column($0) }
                        let product = try cache.build(geometry, columns: prepared, view: view, materials: materials, tiles: tiles, check: {})
                        let image = try assertFresh(product, geometry: geometry, columns: prepared, materials: materials, renderer: renderer, scale: 16)
                        return (product, image)
                    }
                    let first = try build()
                    let initial = cache.statistics.builds
                    let above = change(at: .init(x: 0, y: 16, z: 0), to: water)
                    try view.apply([above], forward: true)
                    let next = try build()
                    XCTAssertEqual(cache.statistics.builds, initial + (top == 15 ? 1 : 0))
                    if top == 15 {
                        XCTAssertNotEqual(next.1, first.1)
                    } else {
                        XCTAssertEqual(next.0.identity, first.0.identity)
                        XCTAssertEqual(next.1, first.1)
                        XCTAssertEqual(renderer.lastUploadBytes, 0)
                    }
                    try view.apply([above], forward: false)
                    XCTAssertEqual(try build().1, first.1)
                    try view.apply([above], forward: true)
                    XCTAssertEqual(try build().1, next.1)
                    XCTAssertEqual(cache.statistics.builds, initial + (top == 15 ? 1 : 0))
                }
            }
        }
    }

    private func change(at point: BlockPosition, to state: BlockState) -> PageChange {
        let page = SectionPage(y: point.section, palette: [state], indices: Array(repeating: 0, count: 4096))
        return PageChange(address: PageAddress(column: point.column, y: point.section), before: nil, after: PagePatch(page: page, removedObjects: []))
    }

    private func assertFresh(
        _ product: MapRasterProduct, geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        renderer: MapMetalRenderer, scale: Int = 1
    ) throws -> [UInt8] {
        let reference = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        XCTAssertEqual(product.raster.pixels, reference.pixels)
        XCTAssertEqual(product.raster.depths, reference.depths)
        XCTAssertEqual(product.raster.known, reference.known)
        XCTAssertEqual(product.raster.terrainHeights, reference.terrainHeights)
        XCTAssertEqual(product.raster.unknownDepths, reference.unknownDepths)
        let textures = try MapTextureGrid.build(reference, geometry: geometry, columns: columns, materials: materials, cache: MapTileCache(), check: {})
        func frame(_ value: MapRasterProduct) -> MapFrame {
            let raster = geometry.mode == .projection ? value.raster.resolvedSurface() : value.raster
            var frame = MapFrame(
                origin: geometry.bounds.lower.column, width: geometry.width, pixels: raster.pixels, loaded: columns.count, total: geometry.columns.count,
                geometry: geometry, depths: raster.depths, terrainHeights: raster.terrainHeights, textures: value.textures, known: raster.known)
            frame.rasterLayout = value.layout
            return frame
        }
        let actual = frame(product)
        let expected = frame(MapRasterProduct(raster: reference, textures: textures))
        for y in 0..<geometry.height {
            for x in 0..<geometry.width {
                let px = (Double(x) + 0.5) / Double(geometry.width)
                let py = (Double(y) + 0.5) / Double(geometry.height)
                XCTAssertEqual(actual.exactPosition(x: px, z: py), expected.exactPosition(x: px, z: py))
            }
        }
        return try autoreleasepool {
            let image = try renderer.snapshot(frame: actual, region: actual.region, width: geometry.width * scale, height: geometry.height * scale)
            let fresh = try MapMetalRenderer(device: renderer.device).snapshot(
                frame: expected, region: expected.region, width: geometry.width * scale, height: geometry.height * scale)
            XCTAssertEqual(image.pixels, fresh.pixels)
            return image.pixels
        }
    }
}
