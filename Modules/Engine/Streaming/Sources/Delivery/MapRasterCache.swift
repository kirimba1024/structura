import Assets
import Document
import Foundation
import MapsCore
import Meshing
import Synchronization
import WorldModel

package final class MapRasterCache: Sendable {
    fileprivate struct Source: Hashable, Sendable {
        let address: ColumnAddress
        let fingerprint: UInt32?
        let version: DocumentColumnVersion
    }
    fileprivate struct Key: Hashable, Sendable {
        let lower: BlockPosition
        let upper: BlockPosition
        let projection: OrthographicProjection
        let mode: MapMode
        let plane: Int
        let startsAtPlane: Bool
        let sources: [Source]
        let textured: Bool
        let materials: Data

        var geometry: MapGeometry {
            MapGeometry(bounds: BlockSelection(lower, upper), projection: projection, mode: mode, plane: plane, startsAtPlane: startsAtPlane)
        }

        var band: Band? {
            guard projection.depthAxis != 1, mode == .projection, startsAtPlane else { return nil }
            var low = geometry.low
            var high = geometry.high
            low[projection.depthAxis] = 0
            high[projection.depthAxis] = 0
            return Band(lower: low, upper: high, projection: projection, textured: textured, materials: materials)
        }
    }
    fileprivate struct Band: Hashable, Sendable {
        let lower: SIMD3<Int>
        let upper: SIMD3<Int>
        let projection: OrthographicProjection
        let textured: Bool
        let materials: Data
    }
    private struct Entry {
        let product: MapRasterProduct
        let bytes: Int
    }
    package struct Plan: Sendable {
        package let neededColumns: [ColumnAddress]
        fileprivate let cached: [Key: MapRasterProduct]
    }
    private struct State {
        var entries: [Key: Entry] = [:]
        var bands: [Band: Key] = [:]
        var order = RecencyOrder<Key>()
        var builds = 0
        var hits = 0
        var reused = 0
        var textureReuses = 0
        var rayMilliseconds = 0.0
        var textureMilliseconds = 0.0
        var bytes = 0
        var assembled: MapRasterProduct?
    }
    private let state = Mutex(State())
    private let byteLimit: Int
    private let countLimit: Int

    package init(byteLimit: Int = 48 << 20, countLimit: Int = 8192) {
        self.byteLimit = max(0, byteLimit)
        self.countLimit = max(0, countLimit)
    }

    package var statistics:
        (builds: Int, hits: Int, entries: Int, bytes: Int, reused: Int, textureReuses: Int, rayMilliseconds: Double, textureMilliseconds: Double)
    {
        state.withLock { ($0.builds, $0.hits, $0.entries.count, $0.bytes, $0.reused, $0.textureReuses, $0.rayMilliseconds, $0.textureMilliseconds) }
    }

    private func parts(_ geometry: MapGeometry, fingerprints: [ColumnAddress: UInt32], view: DocumentView, textured: Bool, materials: Data) -> [(
        MapGeometry, Key
    )] {
        let axis = geometry.projection.horizontalAxis
        let vertical = geometry.projection.verticalAxis
        let horizontal = floorDiv(geometry.low[axis], 16)...floorDiv(geometry.high[axis], 16)
        let rows = vertical == 1 ? [0] : Array(floorDiv(geometry.low[vertical], 16)...floorDiv(geometry.high[vertical], 16))
        return rows.flatMap { row in
            horizontal.map { column in
                var low = geometry.low
                var high = geometry.high
                low[axis] = column * 16
                high[axis] = column * 16 + 15
                if vertical != 1 {
                    low[vertical] = row * 16
                    high[vertical] = row * 16 + 15
                }
                let bounds = BlockSelection(BlockPosition(x: low.x, y: low.y, z: low.z), BlockPosition(x: high.x, y: high.y, z: high.z))
                let part = MapGeometry(
                    bounds: bounds, projection: geometry.projection, mode: geometry.mode, plane: geometry.plane, startsAtPlane: geometry.startsAtPlane)
                let sources = part.columns.sorted().map {
                    let topSection = bounds.upper.section + (textured && part.projection.depthAxis != 1 ? 1 : 0)
                    return Source(
                        address: $0, fingerprint: fingerprints[$0], version: view.version(at: $0, sections: bounds.lower.section...topSection, entities: false))
                }
                return (
                    part,
                    Key(
                        lower: bounds.lower, upper: bounds.upper, projection: geometry.projection, mode: geometry.mode,
                        plane: geometry.mode == .surface
                            || geometry.mode == .projection && (!geometry.startsAtPlane || sources.allSatisfy { $0.fingerprint == nil }) ? 0 : geometry.plane,
                        startsAtPlane: geometry.startsAtPlane,
                        sources: sources, textured: textured, materials: materials)
                )
            }
        }
    }

    package func prepare(
        _ geometry: MapGeometry, fingerprints: [ColumnAddress: UInt32], view: DocumentView, materials: MaterialLibrary,
        check: @Sendable () throws -> Void
    ) throws -> Plan {
        guard geometry.step == 1 else { return Plan(neededColumns: geometry.columns, cached: [:]) }
        var needed = Set<ColumnAddress>()
        var cached: [Key: MapRasterProduct] = [:]
        for (part, key) in parts(geometry, fingerprints: fingerprints, view: view, textured: !materials.textures.isEmpty, materials: materials.fingerprint) {
            try check()
            if let product = state.withLock({ $0.entries[key]?.product }) { cached[key] = product } else { needed.formUnion(part.columns) }
        }
        return Plan(neededColumns: needed.sorted(), cached: cached)
    }

    package func build(
        _ geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], view: DocumentView, materials: MaterialLibrary,
        fingerprints: [ColumnAddress: UInt32]? = nil,
        plan: Plan? = nil,
        tiles: MapTileCache, check: @Sendable () throws -> Void
    ) throws -> MapRasterProduct {
        guard geometry.step == 1 else {
            return MapRasterProduct(raster: try MapProjectionRaster.build(geometry, columns: columns, materials: materials, check: check), textures: nil)
        }
        let assembled = state.withLock { state in
            let previous = state.assembled
            state.bytes -= previous?.byteCount ?? 0
            state.assembled = nil
            return previous
        }
        let fingerprints = (fingerprints ?? [:]).merging(columns.mapValues(\.fingerprint)) { _, new in new }
        let requests = parts(geometry, fingerprints: fingerprints, view: view, textured: !materials.textures.isEmpty, materials: materials.fingerprint)
        var products: [(MapGeometry, MapRasterProduct)] = []
        for (part, key) in requests {
            try check()
            if let reserved = plan?.cached[key] {
                state.withLock { $0.hits += 1 }
                products.append((part, reserved))
                continue
            }
            if let product = state.withLock({ state -> MapRasterProduct? in
                guard let entry = state.entries[key] else { return nil }
                state.hits += 1
                state.order.touch(key)
                if let band = key.band { state.bands[band] = key }
                return entry.product
            }) {
                products.append((part, product))
                continue
            }
            guard key.sources.allSatisfy({ $0.fingerprint == nil || columns[$0.address] != nil }) else { throw CancellationError() }
            let captured = Dictionary(part.columns.compactMap { address in columns[address].map { (address, $0) } }, uniquingKeysWith: { first, _ in first })
            let previous = state.withLock { state -> (geometry: MapGeometry, product: MapRasterProduct, knownPixelsOnly: Bool)? in
                guard let band = key.band, let previous = state.bands[band], let entry = state.entries[previous],
                    previous.sources.contains(where: { $0.fingerprint != nil })
                else { return nil }
                let sources = Dictionary(uniqueKeysWithValues: previous.sources.map { ($0.address, $0) })
                if key.sources.allSatisfy({ current in sources[current.address].map { $0 == current } ?? true }) {
                    return (previous.geometry, entry.product, false)
                }
                guard previous.geometry == part,
                    key.sources.allSatisfy({ current in
                        guard let old = sources[current.address] else { return false }
                        return old == current || old.fingerprint == nil && current.fingerprint != nil
                    })
                else { return nil }
                return (previous.geometry, entry.product, true)
            }
            let seed = previous.map { MapSideProjectionRaster.Seed(geometry: $0.geometry, raster: $0.product.raster, knownPixelsOnly: $0.knownPixelsOnly) }
            let began = ProcessInfo.processInfo.systemUptime
            let raster: ProjectedMap
            if let seed {
                raster = try MapSideProjectionRaster.build(part, columns: captured, materials: materials, seed: seed, check: check)
            } else {
                raster = try MapProjectionRaster.build(part, columns: captured, materials: materials, check: check)
            }
            let rayEnd = ProcessInfo.processInfo.systemUptime
            let textureSeed = previous.flatMap { previous in
                previous.product.textures.map { (geometry: previous.geometry, map: previous.product.raster, grid: $0) }
            }
            let textures = try MapTextureGrid.build(
                raster, geometry: part, columns: captured, materials: materials, cache: tiles, seed: textureSeed,
                knownPixelsOnly: previous?.knownPixelsOnly ?? false, check: check)
            let textureEnd = ProcessInfo.processInfo.systemUptime
            let product = MapRasterProduct(raster: raster, textures: textures)
            try check()
            state.withLock { state in
                state.builds += 1
                state.rayMilliseconds += (rayEnd - began) * 1000
                state.textureMilliseconds += (textureEnd - rayEnd) * 1000
                state.textureReuses += textures?.reusedPixels ?? 0
                if seed != nil { state.reused += 1 }
                state.bytes -= state.entries[key]?.bytes ?? 0
                let bytes = product.byteCount + 512 + RecencyOrder<Key>.entryBytes + key.sources.reduce(0) { $0 + 128 + $1.version.pages.count * 128 }
                state.entries[key] = Entry(product: product, bytes: bytes)
                state.bytes += bytes
                state.order.touch(key)
                if let band = key.band { state.bands[band] = key }
                while state.bytes > byteLimit || state.entries.count > countLimit,
                    let oldest = state.order.oldest
                {
                    state.bytes -= state.entries.removeValue(forKey: oldest)!.bytes
                    state.order.remove(oldest)
                    if let band = oldest.band, state.bands[band] == oldest { state.bands[band] = nil }
                }
            }
            products.append((part, product))
        }
        let product = try MapRasterAssembly.build(products, geometry: geometry, previous: assembled, check: check)
        try check()
        state.withLock { state in
            state.bytes -= state.assembled?.byteCount ?? 0
            state.assembled = nil
            if product.byteCount <= byteLimit - state.bytes, countLimit > 0 {
                state.assembled = product
                state.bytes += product.byteCount
            }
        }
        return product
    }
}
