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

@testable import WorldModel

final class MapProjectionContinuityTests: XCTestCase {
    @MainActor func testUnknownForegroundNeverDisplaysDistantTerrainAsAResolvedSurface() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(90), 120, 150, 255], count: 256).flatMap { $0 })], layers: ["stone": 0])
        let store = WorldStore(world: world)
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        _ = try await store.read(.init(x: 0, z: 0))
        await overview.waitUntilIdle()
        let geometry = MapGeometry(
            bounds: .init(.init(x: 0, y: 0, z: -16), .init(x: 15, y: 15, z: 15)),
            projection: .north, mode: .projection, plane: -16, startsAtPlane: true)
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.append($0) }
        await map.update(geometry: geometry, view: DocumentView(), revision: 1, includeMarkers: false)
        await map.waitUntilIdle()
        let unresolved = try XCTUnwrap(frames.last)
        XCTAssertTrue(unresolved.known?.allSatisfy { $0 == 0 } == true)
        XCTAssertTrue(stride(from: 3, to: unresolved.pixels.count, by: 4).allSatisfy { unresolved.pixels[$0] == 0 })
        XCTAssertTrue(unresolved.depths?.allSatisfy { $0 == -1 } == true)
        XCTAssertTrue(unresolved.textures?.indices.allSatisfy { $0 == 0 } ?? true)
        var view = DocumentView()
        let near = ColumnAddress(x: 0, z: -1)
        view.created[near] = ChunkColumn(address: near, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 1)
        await map.update(geometry: geometry, view: view, revision: 2, includeMarkers: false)
        await map.waitUntilIdle()
        let resolved = try XCTUnwrap(frames.last)
        XCTAssertTrue(resolved.known?.allSatisfy { $0 == 255 } == true)
        XCTAssertTrue(stride(from: 3, to: resolved.pixels.count, by: 4).contains { resolved.pixels[$0] > 0 })
        XCTAssertTrue(resolved.depths?.contains { $0 >= 16 } == true)
        XCTAssertTrue(resolved.textures?.indices.contains { $0 > 0 } == true)
        await map.finish()
        await overview.stop()
    }

    func testKnownWaterKeepsItsFirstHitAndRebuildsBackgroundAsRearColumnsArrive() throws {
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let near = ColumnAddress(x: 0, z: 0)
        let far = ColumnAddress(x: 0, z: 1)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        let front = ChunkColumn(
            address: near, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air, water], indices: indices)], sourceBytes: 0, fingerprint: 1)
        let air = ChunkColumn(address: far, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 2)
        let solid = ChunkColumn(
            address: far, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0,
            fingerprint: 3)
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 0, y: 0, z: 31)), projection: .north, mode: .projection, plane: 0, startsAtPlane: true)
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: "water_still", rgba: Array(repeating: [UInt8(20), 70, 180, 100], count: 256).flatMap { $0 }),
                TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(180), 90, 30, 255], count: 256).flatMap { $0 }),
            ], layers: ["water_still": 0, "stone": 1])
        let cache = MapRasterCache()
        let tiles = MapTileCache()
        var images: [[UInt8]] = []
        for columns in [[near: front], [near: front, far: air], [near: front, far: solid], [near: front, far: air]] {
            let actual = try cache.build(geometry, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
            let fresh = try MapRasterCache().build(geometry, columns: columns, view: DocumentView(), materials: materials, tiles: MapTileCache(), check: {})
            XCTAssertEqual(actual.raster.depths, [0])
            XCTAssertEqual(actual.raster.known, Data([255]))
            let grid = try XCTUnwrap(actual.textures)
            let expected = try XCTUnwrap(fresh.textures)
            let image = grid.tiles[Int(grid.indices[0]) - 1].pixels
            XCTAssertEqual(image, expected.tiles[Int(expected.indices[0]) - 1].pixels)
            images.append(image)
        }
        XCTAssertEqual(images[0], images[1])
        XCTAssertNotEqual(images[1], images[2])
        XCTAssertEqual(images[1], images[3])
    }

    func testZoomWindowsAndPartialColumnsMatchIndependentFirstHitsAcrossNegativeChunkSeams() throws {
        let palette = [BlockState.air, BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:dirt", properties: [:])]
        var complete: [ColumnAddress: ChunkColumn] = [:]
        for z in -4...1 {
            for x in -4...1 {
                let address = ColumnAddress(x: x, z: z)
                var indices = [UInt16](repeating: 0, count: 4096)
                for y in 0..<16 {
                    for z in 0..<16 {
                        for x in 0..<16 {
                            let height = 4 + ((address.x * 16 + x) & 7) + ((address.z * 16 + z) & 3)
                            if y <= height { indices[x + z * 16 + y * 256] = y == height ? 2 : 1 }
                        }
                    }
                }
                complete[address] = ChunkColumn(
                    address: address, dataVersion: 3955,
                    sections: [0: SectionPage(y: 0, palette: palette, indices: indices)], sourceBytes: 0, fingerprint: UInt32((z + 4) * 6 + x + 5))
            }
        }
        let materials = MaterialLibrary(textures: [], layers: [:])
        let view = DocumentView()
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            let cache = MapRasterCache()
            let tiles = MapTileCache()
            for width in [17, 31, 48, 32, 17] {
                let low = SIMD3(-49, -4, -49)
                var high = SIMD3(14, 23, 14)
                high[direction.horizontalAxis] = low[direction.horizontalAxis] + width - 1
                for plane in [-33, -32, -17, -16, -17, -33] {
                    let geometry = MapGeometry(
                        bounds: .init(.init(x: low.x, y: low.y, z: low.z), .init(x: high.x, y: high.y, z: high.z)),
                        projection: direction, mode: .projection, plane: plane, startsAtPlane: true)
                    for columns in [complete, complete.filter { ($0.key.x + $0.key.z) % 3 != 0 }, complete] {
                        let actual = try cache.build(geometry, columns: columns, view: view, materials: materials, tiles: tiles, check: {})
                        try compare(actual.raster, geometry: geometry, columns: columns)
                    }
                }
            }
        }
    }

    func testReportedSavedWorldPlanesMatchIndependentFirstHits() throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_REGRESSION_WORLD"] else {
            throw XCTSkip("Explicit read-only check of the reported world")
        }
        let reader = AnvilReader(world: URL(fileURLWithPath: path))
        let materials = MaterialLibrary(textures: [], layers: [:])
        for direction in [OrthographicProjection.north, .east] {
            let low = direction == .north ? BlockPosition(x: -128, y: 64, z: -263) : .init(x: -214, y: 64, z: -320)
            let high = direction == .north ? BlockPosition(x: -1, y: 319, z: -104) : .init(x: -55, y: 319, z: -193)
            let geometry = MapGeometry(
                bounds: .init(low, high), projection: direction, mode: .projection,
                plane: direction == .north ? -263 : -55, startsAtPlane: true)
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for address in geometry.columns { columns[address] = try reader.read(address) }
            let cache = MapRasterCache()
            let tiles = MapTileCache()
            for loaded in [columns, columns.filter { ($0.key.x + $0.key.z) % 3 != 0 }, columns] {
                let actual = try cache.build(geometry, columns: loaded, view: DocumentView(), materials: materials, tiles: tiles, check: {})
                try compare(actual.raster, geometry: geometry, columns: loaded)
            }
        }
    }

    private func compare(_ actual: ProjectedMap, geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn]) throws {
        var expected = [Int32](repeating: -1, count: geometry.width * geometry.height)
        var known = Data(repeating: 255, count: expected.count)
        for y in 0..<geometry.height {
            for x in 0..<geometry.width {
                let index = x + y * geometry.width
                for depth in geometry.depthRange(isCave: false) {
                    let point = geometry.position(x: x, y: y, depth: depth)
                    guard let column = columns[point.column] else {
                        known[index] = 0
                        continue
                    }
                    let state = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
                    if state.isOmitted {
                        known[index] = 0
                        continue
                    }
                    if !state.isAir {
                        expected[index] = Int32(depth)
                        break
                    }
                }
            }
        }
        if let index = expected.indices.first(where: { actual.depths[$0] != expected[$0] || actual.known?[$0] != known[$0] }) {
            XCTFail(
                "\(geometry.projection) plane \(geometry.plane), width \(geometry.width), pixel \(index%geometry.width),\(index/geometry.width): depth \(actual.depths[index]) vs \(expected[index]), known \(actual.known?[index] ?? 0) vs \(known[index])"
            )
        }
    }
}
