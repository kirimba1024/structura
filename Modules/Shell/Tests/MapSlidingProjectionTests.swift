import Assets
import Document
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapSlidingProjectionTests: XCTestCase {
    private func columns() -> [ColumnAddress: ChunkColumn] {
        let palette = [
            BlockState.air, BlockState(name: "minecraft:stone", properties: [:]),
            BlockState(name: "minecraft:glass", properties: [:]), BlockState.omitted,
        ]
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in -3...3 {
            for x in -3...3 where (x, z) != (1, -1) {
                let address = ColumnAddress(x: x, z: z)
                let indices = (0..<4096).map { i -> UInt16 in
                    let wx = x * 16 + i % 16
                    let wz = z * 16 + i / 16 % 16
                    let y = i / 256
                    if y > 11 { return 0 }
                    if y == 11 { return 3 }
                    if (wx + 2 * wz + y) % 13 == 0 { return y % 2 == 0 ? 1 : 2 }
                    return 0
                }
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955,
                    sections: [0: SectionPage(y: 0, palette: palette, indices: indices)], sourceBytes: 0, fingerprint: 1)
            }
        }
        return columns
    }

    private func geometry(_ projection: OrthographicProjection, plane: Int) -> MapGeometry {
        var low = SIMD3(-31, -3, -31)
        var high = SIMD3(30, 19, 30)
        low[projection.depthAxis] += plane
        high[projection.depthAxis] += plane
        return MapGeometry(
            bounds: BlockSelection(.init(x: low.x, y: low.y, z: low.z), .init(x: high.x, y: high.y, z: high.z)),
            projection: projection, mode: .projection, plane: plane, startsAtPlane: true)
    }

    private func equivalent(_ product: MapRasterProduct, _ geometry: MapGeometry, _ columns: [ColumnAddress: ChunkColumn], _ materials: MaterialLibrary) throws
    {
        let expected = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        XCTAssertEqual(product.raster.pixels, expected.pixels)
        XCTAssertEqual(product.raster.depths, expected.depths)
        if product.raster.known != expected.known {
            let index = expected.depths.indices.first { product.raster.known?[$0] != expected.known?[$0] }!
            XCTFail("Known mismatch: \(geometry.projection), plane \(geometry.plane), pixel \(index%geometry.width),\(index/geometry.width)")
        }
        let textures = try MapTextureGrid.build(expected, geometry: geometry, columns: columns, materials: materials, cache: MapTileCache(), check: {})
        if product.textures == nil { XCTAssertTrue(textures?.indices.allSatisfy { $0 == 0 } ?? true) } else { XCTAssertNotNil(textures) }
        if let textures, let actual = product.textures {
            for i in textures.indices.indices {
                let wanted = textures.indices[i]
                let got = actual.indices[i]
                XCTAssertEqual(got == 0, wanted == 0)
                if got > 0, wanted > 0 { XCTAssertEqual(actual.tiles[Int(got) - 1].pixels, textures.tiles[Int(wanted) - 1].pixels) }
            }
        }
    }

    func testForwardBackwardStepsAndChunkBoundariesMatchFullRaysWithUnknownAndTransparentBlocks() throws {
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(90), 120, 150, 255], count: 256).flatMap { $0 })], layers: ["stone": 0])
        let columns = columns()
        for projection in [OrthographicProjection.north, .south, .east, .west] {
            let cache = MapRasterCache()
            let tiles = MapTileCache()
            for plane in [0, 1, 2, 15, 16, 17, 16, 14, -1, -16, -17, 0] {
                let geometry = geometry(projection, plane: plane)
                let product = try cache.build(geometry, columns: columns, view: DocumentView(), materials: materials, tiles: tiles, check: {})
                try equivalent(product, geometry, columns, materials)
            }
            XCTAssertGreaterThan(cache.statistics.reused, 0)
            XCTAssertGreaterThan(cache.statistics.textureReuses, 0)
            XCTAssertLessThanOrEqual(cache.statistics.bytes, 48 << 20)
        }
    }

    func testChangedSourcesEditsPlaneAndMaterialsRejectStaleFirstHit() throws {
        var columns = columns()
        var view = DocumentView()
        let cache = MapRasterCache()
        let tiles = MapTileCache()
        let materials = MaterialLibrary(textures: [], layers: [:])
        var geometry = geometry(.north, plane: 0)
        _ = try cache.build(geometry, columns: columns, view: view, materials: materials, tiles: tiles, check: {})
        let address = ColumnAddress(x: 0, z: 0)
        columns[address] = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [
                0: SectionPage(y: 0, palette: [BlockState(name: "minecraft:gold_block", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))
            ], sourceBytes: 0, fingerprint: 2)
        geometry = self.geometry(.north, plane: 1)
        var product = try cache.build(geometry, columns: columns, view: view, materials: materials, tiles: tiles, check: {})
        try equivalent(product, geometry, columns, materials)
        columns[address] = nil
        view.pageDigests[address] = [0: Data([2])]
        geometry = self.geometry(.north, plane: 2)
        product = try cache.build(geometry, columns: columns, view: view, materials: materials, tiles: tiles, check: {})
        try equivalent(product, geometry, columns, materials)
        geometry = MapGeometry(bounds: geometry.bounds, projection: geometry.projection, mode: .slice, plane: geometry.plane, startsAtPlane: false)
        product = try cache.build(geometry, columns: columns, view: view, materials: materials, tiles: tiles, check: {})
        try equivalent(product, geometry, columns, materials)
        let textured = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: UInt8(120), count: 1024))], layers: ["stone": 0])
        product = try cache.build(geometry, columns: columns, view: view, materials: textured, tiles: tiles, check: {})
        try equivalent(product, geometry, columns, textured)
    }

    func testProgressiveSourcesReuseKnownRaysAndTexturesWithoutKeepingUnknownGapsOrEdits() throws {
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(90), 120, 150, 255], count: 256).flatMap { $0 }),
                TexturePixels(name: "glass", rgba: Array(repeating: [UInt8(170), 210, 230, 80], count: 256).flatMap { $0 }),
            ], layers: ["stone": 0, "glass": 1])
        let source = columns()
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            let geometry = geometry(direction, plane: 0)
            let cache = MapRasterCache()
            let tiles = MapTileCache()
            var loaded: [ColumnAddress: ChunkColumn] = [:]
            var view = DocumentView()
            let ordered = source.keys.sorted {
                let a = abs($0.x) + abs($0.z)
                let b = abs($1.x) + abs($1.z)
                return a == b ? $0 < $1 : a < b
            }
            for start in stride(from: 0, to: ordered.count, by: 4) {
                for address in ordered[start..<min(start + 4, ordered.count)] { loaded[address] = source[address] }
                let product = try cache.build(geometry, columns: loaded, view: view, materials: materials, tiles: tiles, check: {})
                try equivalent(product, geometry, loaded, materials)
            }
            XCTAssertGreaterThan(cache.statistics.reused, 0)
            XCTAssertGreaterThan(cache.statistics.textureReuses, 0)
            let address = ColumnAddress(x: 0, z: 0)
            loaded[address] = ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [
                    0: SectionPage(y: 0, palette: [BlockState(name: "minecraft:gold_block", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))
                ], sourceBytes: 0, fingerprint: 2)
            view.pageDigests[address] = [0: Data([7])]
            var product = try cache.build(geometry, columns: loaded, view: view, materials: materials, tiles: tiles, check: {})
            try equivalent(product, geometry, loaded, materials)
            loaded[address] = nil
            product = try cache.build(geometry, columns: loaded, view: view, materials: materials, tiles: tiles, check: {})
            try equivalent(product, geometry, loaded, materials)
        }
    }

    func testTextureDependenciesIncludeFluidCoverAboveTopSection() throws {
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let address = ColumnAddress(x: 0, z: 0)
        var column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [water], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 1)
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "water_still", rgba: Array(repeating: [UInt8(30), 80, 190, 128], count: 256).flatMap { $0 })],
            layers: ["water_still": 0])
        let geometry = MapGeometry(
            bounds: BlockSelection(.init(x: 0, y: 15, z: 0), .init(x: 15, y: 15, z: 15)),
            projection: .north, mode: .projection, plane: 0, startsAtPlane: true)
        let cache = MapRasterCache()
        let tiles = MapTileCache()
        _ = try cache.build(geometry, columns: [address: column], view: DocumentView(), materials: materials, tiles: tiles, check: {})
        let before = cache.statistics.builds
        var sections = column.sections
        sections[1] = SectionPage(y: 1, palette: [water], indices: [UInt16](repeating: 0, count: 4096))
        column = ChunkColumn(address: address, dataVersion: column.dataVersion, sections: sections, sourceBytes: 0, fingerprint: column.fingerprint)
        var view = DocumentView()
        view.pageDigests[address] = [1: Data([9])]
        let actual = try cache.build(geometry, columns: [address: column], view: view, materials: materials, tiles: tiles, check: {})
        XCTAssertGreaterThan(cache.statistics.builds, before)
        try equivalent(actual, geometry, [address: column], materials)
    }
}
