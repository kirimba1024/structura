import Assets
import Document
import Foundation
import MapsCore
import Meshing
import Synchronization
import WorldModel

package final class MapSurfaceCache: Sendable {
    private struct Key: Hashable, Sendable {
        let address: ColumnAddress
        let minimum: Int
        let maximum: Int
        let projection: OrthographicProjection
        let mode: MapMode
        let plane: Int
        let startsAtPlane: Bool
        let source: UInt32
        let version: DocumentColumnVersion
        let materials: Data
    }
    private struct Entry {
        let raster: ProjectedMap
        let bytes: Int
    }
    private struct State {
        var entries: [Key: Entry] = [:]
        var order = RecencyOrder<Key>()
        var builds = 0
        var hits = 0
        var bytes = 0
    }
    private let state = Mutex(State())
    private let countLimit: Int
    private let byteLimit: Int

    package init(countLimit: Int = 2048, byteLimit: Int = 8 << 20) {
        self.countLimit = max(1, countLimit)
        self.byteLimit = max(1, byteLimit)
    }

    package var statistics: (builds: Int, hits: Int, entries: Int, bytes: Int) {
        state.withLock { ($0.builds, $0.hits, $0.entries.count, $0.bytes) }
    }

    package func build(
        _ geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], view: DocumentView,
        materials: MaterialLibrary, check: @Sendable () throws -> Void
    ) throws -> ProjectedMap {
        guard geometry.projection.depthAxis == 1 else {
            return try MapProjectionRaster.build(geometry, columns: columns, materials: materials, check: check)
        }
        var tiles: [ColumnAddress: ProjectedMap] = [:]
        let dependencies = geometry.rasterDependencies
        for address in geometry.columns {
            try check()
            guard let column = columns[address] else { continue }
            let key = Key(
                address: address, minimum: geometry.low.y, maximum: geometry.high.y,
                projection: geometry.projection, mode: geometry.mode,
                plane: geometry.mode == .surface ? 0 : geometry.plane,
                startsAtPlane: geometry.startsAtPlane,
                source: column.fingerprint,
                version: view.version(
                    at: address, sections: dependencies.lower.section...dependencies.upper.section,
                    entities: false), materials: materials.fingerprint)
            let cached = state.withLock { state -> ProjectedMap? in
                guard let entry = state.entries[key] else { return nil }
                state.hits += 1
                state.order.touch(key)
                return entry.raster
            }
            if let cached {
                tiles[address] = cached
                continue
            }
            let bounds = BlockSelection(
                BlockPosition(x: address.x * 16, y: geometry.low.y, z: address.z * 16),
                BlockPosition(x: address.x * 16 + 15, y: geometry.high.y, z: address.z * 16 + 15))
            let tile = MapGeometry(
                bounds: bounds, projection: geometry.projection, mode: geometry.mode, plane: geometry.plane, startsAtPlane: geometry.startsAtPlane)
            let raster = try MapSurfaceRaster.build(
                tile, columns: [address: column], materials: materials, check: check)
            state.withLock { state in
                state.builds += 1
                let bytes =
                    raster.pixels.count + raster.depths.count * 4 + (raster.terrainHeights?.count ?? 0) * 4 + (raster.known?.count ?? 0) + 256
                    + RecencyOrder<Key>.entryBytes + key.version.pages
                    .count * 128
                state.bytes -= state.entries[key]?.bytes ?? 0
                state.entries[key] = Entry(raster: raster, bytes: bytes)
                state.order.touch(key)
                state.bytes += bytes
                while state.entries.count > countLimit || state.bytes > byteLimit,
                    let oldest = state.order.oldest
                {
                    state.bytes -= state.entries.removeValue(forKey: oldest)!.bytes
                    state.order.remove(oldest)
                }
            }
            tiles[address] = raster
        }
        var pixels = [UInt32](repeating: 0, count: geometry.width * geometry.height)
        var depths = [Int32](repeating: -1, count: geometry.width * geometry.height)
        var known = [UInt8](repeating: 0, count: geometry.width * geometry.height)
        var terrainHeights = geometry.mode == .surface && geometry.projection == .top ? [Int32](repeating: .min, count: geometry.width * geometry.height) : nil
        for (address, tile) in tiles {
            try check()
            let step = geometry.step
            let dx = address.x * 16 - geometry.low.x
            let dz = address.z * 16 - geometry.low.z
            let x0 = max(0, (dx + step - 1) / step)
            let x1 = min(geometry.width, (dx + 16 + step - 1) / step)
            let y0 = max(0, (dz + step - 1) / step)
            let y1 = min(geometry.height, (dz + 16 + step - 1) / step)
            guard x0 < x1, y0 < y1 else { continue }
            tile.pixels.withUnsafeBytes { bytes in
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let source = x * step - dx + (y * step - dz) * 16
                        let target = x + y * geometry.width
                        pixels[target] = bytes.loadUnaligned(fromByteOffset: source * 4, as: UInt32.self)
                        depths[target] = tile.depths[source]
                        known[target] = tile.known?[source] ?? 255
                        terrainHeights?[target] = tile.terrainHeights?[source] ?? .min
                    }
                }
            }
        }
        return ProjectedMap(pixels: pixels.withUnsafeBytes { Data($0) }, depths: depths, known: Data(known), terrainHeights: terrainHeights)
    }
}
