import AtlasCore
import Foundation
import WorldModel

package actor WorldAtlasImages {
    private struct Key: Hashable {
        let source: String
        let tile: AtlasTileKey
    }
    private var values: [Key: WorldAtlasImage] = [:]
    private var order: [Key] = []
    private var bytes = 0
    private let byteLimit = 64 << 20

    package init() {}

    package func loadPinned(_ keys: [AtlasTileKey],root: URL,source: String,world: URL,retaining lease: WorldAtlasCache.Lease? = nil) throws -> (images: [AtlasTileKey:WorldAtlasImage],lease: WorldAtlasCache.Lease?) {
        let retained = lease.flatMap { $0.protects(root: root,source: source) ? $0 : nil }
        let lease = try retained ?? WorldAtlasCache.readLease(root: root,source: source,world: world)
        let images = try load(keys,root: root,source: source,world: world)
        try Task.checkCancellation()
        return (images,lease)
    }

    package func load(_ keys: [AtlasTileKey], root: URL, source: String, world: URL) throws -> [AtlasTileKey: WorldAtlasImage] {
        let store = try AtlasTileStore(directory: root, sourceKey: source, world: world)
        var result: [AtlasTileKey: WorldAtlasImage] = [:]
        for tile in keys.prefix(64) {
            try Task.checkCancellation()
            let key = Key(source: source, tile: tile)
            let image: WorldAtlasImage
            if let cached = values[key] {
                image = cached
            } else {
                guard let value = try store.read(tile) else { throw WorldError.invalid("An atlas tile is missing. Refresh the saved overview") }
                image = WorldAtlasImage(value)
                while bytes + image.byteCount > byteLimit, let oldest = order.first {
                    order.removeFirst()
                    if let removed = values.removeValue(forKey: oldest) { bytes -= removed.byteCount }
                }
                values[key] = image
                bytes += image.byteCount
            }
            order.removeAll { $0 == key }
            order.append(key)
            result[tile] = image
        }
        return result
    }
    package func clear() {
        values = [:]
        order = []
        bytes = 0
    }
    package func invalidate(_ tile: AtlasTileKey, source: String) {
        let key = Key(source: source, tile: tile)
        if let removed = values.removeValue(forKey: key) { bytes -= removed.byteCount }
        order.removeAll { $0 == key }
    }
    package var retainedBytes: Int { bytes }
}
