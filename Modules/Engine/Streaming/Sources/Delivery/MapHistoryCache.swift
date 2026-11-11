import Assets
import Foundation
import MapsCore
import Meshing
import Synchronization
import WorldModel

package struct MapSurfaceSnapshot: Sendable {
    package let tile: MapOverviewColumn
    package let revision: UInt64
    package init(tile: MapOverviewColumn, revision: UInt64) {
        self.tile = tile
        self.revision = revision
    }
}

package final class MapHistoryCache: Sendable {
    private struct Entry {
        let revision: UInt64
        let minimum: Int
        let maximum: Int
        let product: MapRasterProduct
        let images: [Data]
        let materials: Data
        var bytes: Int {
            product.raster.pixels.count + product.raster.depths.count * 4 + (product.raster.terrainHeights?.count ?? 0) * 4 + (product.raster.known?.count ?? 0)
                + (product.textures?.indices.count ?? 0) * 2 + images.count * 64 + materials.count + 256 + RecencyOrder<ColumnAddress>.entryBytes
        }
    }
    private struct Image {
        let key: Data
        let raster: RasterImage
        var references = 0
        var bytes: Int { raster.pixels.count * 2 + 128 }
    }
    private struct State {
        var entries: [ColumnAddress: Entry] = [:]
        var images: [Data: Image] = [:]
        var order = RecencyOrder<ColumnAddress>()
        var bytes = 0
        var builds = 0
        var hits = 0
        var evictions = 0
        var assembled: MapRasterProduct?

        mutating func remove(_ address: ColumnAddress) {
            guard let entry = entries.removeValue(forKey: address) else { return }
            order.remove(address)
            bytes -= entry.bytes
            for key in entry.images {
                guard var image = images[key] else { continue }
                image.references -= 1
                if image.references == 0 {
                    bytes -= image.bytes
                    images[key] = nil
                } else {
                    images[key] = image
                }
            }
        }

        mutating func share(_ textures: MapTextureGrid?) -> (MapTextureGrid?, [Data]) {
            guard let textures else { return (nil, []) }
            var keys: [Data] = []
            var rasters: [RasterImage] = []
            for raster in textures.tiles {
                let key = Data(raster.pixels)
                var image = images[key] ?? Image(key: key, raster: raster)
                if image.references == 0 { bytes += image.bytes }
                image.references += 1
                images[key] = image
                keys.append(image.key)
                rasters.append(image.raster)
            }
            return (MapTextureGrid(indices: textures.indices, tiles: rasters), keys)
        }
    }
    private let state = Mutex(State())
    private let byteLimit: Int

    package init(byteLimit: Int = 16 << 20) { self.byteLimit = max(0, byteLimit) }

    package var statistics: MapHistoryCacheMetrics {
        state.withLock { MapHistoryCacheMetrics(builds: $0.builds, hits: $0.hits, entries: $0.entries.count, bytes: $0.bytes, evictions: $0.evictions) }
    }

    package func build(
        _ sources: [MapSurfaceSnapshot], geometry: MapGeometry, materials: MaterialLibrary, tiles: MapTileCache,
        check: @Sendable () throws -> Void
    ) throws -> MapFrame {
        guard geometry.step == 1 else {
            return try MapHistoryRaster.build(sources.map(\.tile), geometry: geometry, materials: materials, check: check, nativeTextures: true, cache: tiles)
        }
        let assembled = state.withLock { state in
            let previous = state.assembled
            state.bytes -= previous?.byteCount ?? 0
            state.assembled = nil
            return previous
        }
        let requested = Set(sources.map { $0.tile.address })
        var parts: [(MapGeometry, MapRasterProduct)] = []
        for snapshot in sources.sorted(by: { $0.tile.address < $1.tile.address }) {
            try check()
            let source = snapshot.tile
            let part = MapGeometry(
                bounds: BlockSelection(
                    BlockPosition(x: source.address.x * 16, y: geometry.low.y, z: source.address.z * 16),
                    BlockPosition(x: source.address.x * 16 + 15, y: geometry.high.y, z: source.address.z * 16 + 15)), projection: .top, mode: .surface, plane: 0
            )
            if let product = state.withLock({ state -> MapRasterProduct? in
                guard let entry = state.entries[source.address], entry.materials == materials.fingerprint, entry.minimum == geometry.low.y,
                    entry.maximum == geometry.high.y,
                    entry.revision == snapshot.revision
                else { return nil }
                state.hits += 1
                state.order.touch(source.address)
                return entry.product
            }) {
                parts.append((part, product))
                continue
            }
            let product: MapRasterProduct
            if let colors = source.surface, let heights = source.heights, colors.count == 256, heights.count == 256 {
                var builder = MapTextureBuilder(cache: tiles, projection: .top, materials: materials)
                var indices = !materials.textures.isEmpty ? try source.samples?.textureIndices(&builder) : nil
                if let existing = indices, existing.count < 256 { indices = existing + [UInt16](repeating: 0, count: 256 - existing.count) }
                let depths = heights.map { $0 == Int32.min ? -1 : max(-1, Int32(geometry.high.y) - $0) }
                product = MapRasterProduct(
                    raster: ProjectedMap(
                        pixels: colors.withUnsafeBytes { Data($0) }, depths: depths, known: source.known, terrainHeights: source.terrainHeights),
                    textures: indices.map { MapTextureGrid(indices: $0, tiles: builder.tiles) })
            } else {
                product = MapRasterProduct(
                    raster: ProjectedMap(pixels: Data(count: 1024), depths: [Int32](repeating: -1, count: 256), known: Data(count: 256)), textures: nil)
            }
            try check()
            state.withLock { state in
                state.builds += 1
                state.remove(source.address)
                let (textures, images) = state.share(product.textures)
                let entry = Entry(
                    revision: snapshot.revision, minimum: geometry.low.y, maximum: geometry.high.y,
                    product: MapRasterProduct(raster: product.raster, textures: textures, identity: product.identity), images: images,
                    materials: materials.fingerprint)
                state.entries[source.address] = entry
                state.order.touch(source.address)
                state.bytes += entry.bytes
                while state.bytes > byteLimit, let oldest = state.order.oldest {
                    state.remove(requested.contains(oldest) ? source.address : oldest)
                    state.evictions += 1
                }
            }
            parts.append((part, product))
        }
        let product = try MapRasterAssembly.build(parts, geometry: geometry, previous: assembled, check: check)
        try check()
        state.withLock { state in
            state.bytes -= state.assembled?.byteCount ?? 0
            state.assembled = nil
            if product.byteCount <= byteLimit - state.bytes {
                state.assembled = product
                state.bytes += product.byteCount
            }
        }
        var frame = MapFrame(
            origin: geometry.bounds.lower.column, width: geometry.width, pixels: product.raster.pixels, loaded: sources.count, total: sources.count,
            geometry: geometry, depths: product.raster.depths, terrainHeights: product.raster.terrainHeights, textures: product.textures,
            known: product.raster.known,
            coverage: MapCoverage.rectangles(product.raster.known, width: geometry.width, height: geometry.height))
        frame.rasterLayout = product.layout
        return frame
    }
}
