import Assets
import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapReuseTests: XCTestCase {
    func testSurfaceTilesMatchDirectRasterAcrossModesScalesAndNegativeCoordinates() throws {
        let materials = MaterialLibrary(textures: [], layers: [:])
        let cache = MapSurfaceCache()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for x in -1...1 {
            let address = ColumnAddress(x: x, z: -1)
            var indices = [UInt16](repeating: 0, count: 4096)
            for z in 0..<16 {
                for x in 0..<16 {
                    for y in [0, 1, 8, 15] where (x + z + y) % 3 != 0 { indices[x + z * 16 + y * 256] = 1 }
                }
            }
            let page = SectionPage(y: 0, palette: [BlockState.air, stone], indices: indices)
            columns[address] = ChunkColumn(
                address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: UInt32(x + 1))
        }
        for direction in [OrthographicProjection.top, .bottom] {
            for mode in MapMode.allCases {
                for step in [1, 2, 3] {
                    let bounds = BlockSelection(BlockPosition(x: -7, y: -16, z: -13), BlockPosition(x: 22, y: 31, z: 3))
                    let geometry = MapGeometry(bounds: bounds, projection: direction, mode: mode, plane: 7, step: step)
                    let expected = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
                    let result = try cache.build(
                        geometry, columns: columns, view: DocumentView(), materials: materials, check: {})
                    XCTAssertEqual(result.pixels, expected.pixels)
                    XCTAssertEqual(result.depths, expected.depths)
                    XCTAssertEqual(result.known, expected.known)
                }
            }
        }
    }

    func testPanAndLocalEditOnlyRebuildTheAffectedSurfaceTile() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0, z: 0)
        let column = try XCTUnwrap(AnvilReader(world: world).read(address))
        let materials = MaterialLibrary(textures: [], layers: [:])
        let cache = MapSurfaceCache()
        let geometry = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: 0, y: 0, z: 0), BlockPosition(x: 15, y: 15, z: 15)),
            projection: .top, mode: .surface, plane: 7)
        let first = try cache.build(
            geometry, columns: [address: column], view: DocumentView(), materials: materials, check: {})
        let moved = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: 1, y: 0, z: 1), BlockPosition(x: 14, y: 15, z: 14)),
            projection: .top, mode: .surface, plane: 12)
        _ = try cache.build(moved, columns: [address: column], view: DocumentView(), materials: materials, check: {})
        XCTAssertEqual(cache.statistics.builds, 1)
        XCTAssertEqual(cache.statistics.hits, 1)
        let changed = try EditPreparation.column(
            column, view: DocumentView(),
            edits: [RegionEdit(selection: geometry.bounds, state: BlockState.air)], placements: [[]])
        var view = DocumentView()
        try view.apply(changed.pages, forward: true)
        let empty = try cache.build(
            geometry, columns: [address: view.column(column)], view: view, materials: materials, check: {})
        XCTAssertEqual(cache.statistics.builds, 2)
        XCTAssertTrue(empty.depths.allSatisfy { $0 == -1 })
        XCTAssertTrue(empty.known!.allSatisfy { $0 == 255 })
        try view.apply(changed.pages, forward: false)
        let restored = try cache.build(
            geometry, columns: [address: view.column(column)], view: view, materials: materials, check: {})
        XCTAssertEqual(cache.statistics.builds, 2)
        XCTAssertEqual(restored.pixels, first.pixels)
    }

    @MainActor func testDistantEditsKeepReadyMapWithoutReads() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world, byteLimit: 0)
        let frames = ReuseFrames()
        let map = WorldMap(store: store, materials: MaterialLibrary(textures: [], layers: [:])) { frames.frame = $0 }
        let center = ColumnAddress(x: 0, z: 0)
        await map.update(center: center, radius: 0, slice: nil, view: DocumentView(), revision: 1, detailed: true)
        await map.waitUntilIdle()
        let first = try XCTUnwrap(frames.frame)
        let before = await store.statistics()
        var view = DocumentView()
        let page = SectionPage(y: 0, palette: [BlockState.air], indices: [UInt16](repeating: 0, count: 4096))
        try view.apply(
            [
                PageChange(
                    address: PageAddress(column: ColumnAddress(x: 100, z: 100), y: 0), before: nil,
                    after: PagePatch(page: page, removedObjects: []))
            ], forward: true)
        view.revision = 1
        await map.update(center: center, radius: 0, slice: nil, view: view, revision: 2, detailed: true)
        await map.waitUntilIdle()
        let after = await store.statistics()
        XCTAssertEqual(before.reads, after.reads)
        XCTAssertEqual(before.decodes, after.decodes)
        XCTAssertEqual(frames.frame?.pixels, first.pixels)
        XCTAssertEqual(frames.frame?.revision, 2)
        await map.finish()
    }

    @MainActor func testEditsOutsideReadDepthReuseTheFrameAndVisibleChangesKeepFreshPixelsAndPicking() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: file)
        let source = try XCTUnwrap(AnvilReader(world: world).read(.init(x: 0, z: 0)))
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(90), 120, 150, 255], count: 256).flatMap { $0 }),
                TexturePixels(name: "gold_block", rgba: Array(repeating: [UInt8(240), 200, 40, 255], count: 256).flatMap { $0 }),
            ], layers: ["stone": 0, "gold_block": 1])
        let bounds = BlockSelection(.init(x: -32, y: -32, z: -32), .init(x: 31, y: 31, z: 31))
        func change(at point: BlockPosition) -> PageChange {
            let page = SectionPage(
                y: point.section, palette: [.init(name: "minecraft:gold_block", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))
            return PageChange(address: PageAddress(column: point.column, y: point.section), before: nil, after: PagePatch(page: page, removedObjects: []))
        }
        for direction in OrthographicProjection.allCases {
            for mode in [MapMode.slice, .projection] {
                let geometry = MapGeometry(bounds: bounds, projection: direction, mode: mode, plane: 0, startsAtPlane: mode == .projection)
                let store = WorldStore(world: world)
                _ = try await store.read(source.address)
                let frames = ReuseFrames()
                let map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.frame = $0 }
                var view = DocumentView()
                var ticket: UInt64 = 0
                @MainActor func render() async throws -> MapFrame {
                    ticket += 1
                    frames.frame = nil
                    await map.update(geometry: geometry, view: view, revision: ticket, includeMarkers: false)
                    await map.waitUntilIdle()
                    let frame = try XCTUnwrap(frames.frame)
                    XCTAssertEqual(frame.documentRevision, view.revision)
                    var expected = try MapProjectionRaster.build(geometry, columns: [source.address: view.column(source)], materials: materials)
                    if mode == .projection { expected = expected.resolvedSurface() }
                    XCTAssertEqual(frame.pixels, expected.pixels)
                    XCTAssertEqual(frame.depths, expected.depths)
                    XCTAssertEqual(frame.known, expected.known)
                    let pixel = try XCTUnwrap(expected.depths.indices.first { expected.depths[$0] >= 0 && expected.known?[$0] != 0 })
                    let x = pixel % geometry.width
                    let y = pixel / geometry.width
                    XCTAssertEqual(
                        frame.exactPosition(x: (Double(x) + 0.5) / Double(geometry.width), z: (Double(y) + 0.5) / Double(geometry.height)),
                        geometry.position(x: x, y: y, depth: Int(expected.depths[pixel])))
                    if let unknown = expected.known?.firstIndex(of: 0) {
                        XCTAssertNil(
                            frame.exactPosition(
                                x: (Double(unknown % geometry.width) + 0.5) / Double(geometry.width),
                                z: (Double(unknown / geometry.width) + 0.5) / Double(geometry.height)))
                    }
                    return frame
                }
                do {
                    let first = try await render()
                    let before = await store.statistics()
                    let prepared = await map.statistics()
                    var point = SIMD3<Int>.zero
                    point[direction.depthAxis] = mode == .slice || direction.reverseDepth ? 16 : -16
                    try view.apply([change(at: .init(x: point.x, y: point.y, z: point.z))], forward: true)
                    view.revision += 1
                    let outside = try await render()
                    let reused = await map.statistics()
                    let after = await store.statistics()
                    let previousRaster = try XCTUnwrap(prepared.rasterCache)
                    let currentRaster = try XCTUnwrap(reused.rasterCache)
                    XCTAssertEqual(outside.renderID, first.renderID)
                    XCTAssertEqual(currentRaster.builds, previousRaster.builds)
                    XCTAssertEqual(currentRaster.hits, previousRaster.hits)
                    XCTAssertEqual(after.reads, before.reads)
                    XCTAssertEqual(after.decodes, before.decodes)
                    let visible = change(at: .zero)
                    try view.apply([visible], forward: true)
                    view.revision += 1
                    let edited = try await render()
                    XCTAssertNotEqual(edited.renderID, first.renderID)
                    XCTAssertNotEqual(edited.pixels, first.pixels)
                    try view.apply([visible], forward: false)
                    view.revision += 1
                    let undone = try await render()
                    XCTAssertEqual(undone.pixels, first.pixels)
                    try view.apply([visible], forward: true)
                    view.revision += 1
                    let redone = try await render()
                    XCTAssertEqual(redone.pixels, edited.pixels)
                } catch {
                    await map.finish()
                    throw error
                }
                await map.finish()
            }
        }
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testKnownEmptyPixelsCoverFallbackAndApproximateDepthCannotBeUsedAsExact() throws {
        let materials = MaterialLibrary(textures: [], layers: [:])
        let address = ColumnAddress(x: 0, z: 0)
        let geometry = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: 0, y: 0, z: 0), BlockPosition(x: 31, y: 15, z: 15)),
            projection: .top, mode: .surface, plane: 7)
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let raster = try MapProjectionRaster.build(geometry, columns: [address: column], materials: materials)
        let rectangles = MapCoverage.rectangles(raster.known, width: geometry.width, height: geometry.height)
        XCTAssertEqual(rectangles, [MapPixelRect(x: 0, y: 0, width: 16, height: 16)])
        XCTAssertTrue(raster.pixels.allSatisfy { $0 == 0 })
        var frame = MapFrame(
            origin: address, width: geometry.width, pixels: raster.pixels, loaded: 1, total: 2, geometry: geometry,
            depths: [Int32](repeating: 3, count: geometry.width * geometry.height), known: raster.known)
        XCTAssertNotNil(frame.exactPosition(x: 0.25, z: 0.5))
        XCTAssertNil(frame.exactPosition(x: 0.75, z: 0.5))
        frame.isApproximate = true
        XCTAssertNil(frame.exactPosition(x: 0.25, z: 0.5))
        XCTAssertNil(frame.exactPosition(x: .nan, z: 0.5))
    }

    func testApproximateCaveClickReadsTheChosenFloorAndSlice() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        for y in [2, 12] { indices[1 + 1 * 16 + y * 256] = 1 }
        let column = ChunkColumn(
            address: ColumnAddress(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [BlockState.air, stone], indices: indices)], sourceBytes: 0,
            fingerprint: 0)
        let point = BlockPosition(x: 1, y: 2, z: 1)
        let height = WorldHeight(minimum: 0, height: 16)
        let cave = MapPointQuery(point: point, projection: .top, mode: .cave, plane: 8, height: height)
        XCTAssertEqual(try cave.resolve(column), point)
        let surface = MapPointQuery(point: point, projection: .top, mode: .surface, plane: 8, height: height)
        XCTAssertEqual(try surface.resolve(column), BlockPosition(x: 1, y: 12, z: 1))
        let slice = MapPointQuery(
            point: BlockPosition(x: 1, y: 2, z: 9), projection: .north, mode: .slice, plane: 1, height: height)
        XCTAssertEqual(try slice.resolve(column), point)
    }
}

@MainActor private final class ReuseFrames {
    var frame: MapFrame?
}
