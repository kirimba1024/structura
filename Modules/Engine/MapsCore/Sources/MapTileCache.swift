import Assets
import Foundation
import Meshing
import Minecraft
import Synchronization
import Voxel
import WorldModel

package final class MapTileCache: Sendable {
    private enum Key: Hashable {
        case block(MapTileKey, OrthographicProjection, Data)
        case layers([UInt64])

        var byteCount: Int {
            switch self {
            case .block(let block, _, let materials):
                return 320 + materials.count + block.state.identifier.utf8.count + block.biome.utf8.count + (block.object?.data.byteCount ?? 0)
            case .layers(let images):
                return 192 + images.count * 8
            }
        }
    }
    package struct Texture {
        package let image: RasterImage
        package let identity: UInt64
        package let opaque: Bool

        package init(_ image: RasterImage, identity: UInt64 = 0) {
            self.image = image
            self.identity = identity
            opaque = stride(from: 3, to: image.pixels.count, by: 4).allSatisfy { image.pixels[$0] == 255 }
        }
    }
    private struct Entry {
        let product: Texture
        let bytes: Int
        var referenced = true
    }
    private struct State {
        var entries: [Key: Entry] = [:]
        var slots: [Key?] = []
        var free: [Int] = []
        var hand = 0
        var bytes = 0
        var builds = 0
        var hits = 0
        var blocks = 0
        var composites = 0
        var identities: [Data: UInt64] = [:]
        var identityBytes = 0
        var identityClock: UInt64 = 0

        mutating func evict() {
            while !entries.isEmpty {
                let slot = hand
                hand = (hand + 1) % slots.count
                guard let key = slots[slot], var entry = entries[key] else { continue }
                if entry.referenced {
                    entry.referenced = false
                    entries[key] = entry
                } else {
                    bytes -= entry.bytes
                    entries[key] = nil
                    slots[slot] = nil
                    free.append(slot)
                    return
                }
            }
        }
    }
    private let state = Mutex(State())
    private let countLimit: Int
    private let byteLimit: Int

    package init(countLimit: Int = 4096, byteLimit: Int = 8 << 20) {
        self.countLimit = max(0, countLimit)
        self.byteLimit = max(0, byteLimit)
    }

    package var statistics: (builds: Int, hits: Int, entries: Int, bytes: Int, blocks: Int, composites: Int) {
        state.withLock { ($0.builds, $0.hits, $0.entries.count, $0.bytes + $0.identityBytes, $0.blocks, $0.composites) }
    }

    package func tile(_ blocks: [MapTileKey], projection: OrthographicProjection, materials: MaterialLibrary) throws -> RasterImage {
        try texture(blocks, projection: projection, materials: materials).image
    }

    package func texture(_ blocks: [MapTileKey], projection: OrthographicProjection, materials: MaterialLibrary) throws -> Texture {
        if let block = blocks.first, blocks.count == 1 {
            return try single(block, projection: projection, materials: materials)
        }
        var layers: [Texture] = []
        for block in blocks {
            try Task.checkCancellation()
            let layer = try single(block, projection: projection, materials: materials)
            layers.append(layer)
            if layer.opaque { break }
        }
        return try texture(layers)
    }

    package func texture(_ image: RasterImage) -> Texture {
        Texture(image, identity: identity(image))
    }

    package func texture(_ layers: [Texture]) throws -> Texture {
        if layers.count == 1 { return layers[0] }
        let key = Key.layers(layers.map(\.identity))
        if let product = cached(key) { return product }
        let image = composite(layers.map(\.image))
        try Task.checkCancellation()
        let product = texture(image)
        remember(product, key: key)
        return product
    }

    private func single(_ block: MapTileKey, projection: OrthographicProjection, materials: MaterialLibrary) throws -> Texture {
        let fluid = FluidKind.of(block.state)
        let water = fluid == 1 || block.coveredFluid && fluid != 2
        var canonical = block
        if materials.biomes == nil || BiomeColors.kind(block.state) == nil && !water { canonical.biome = "minecraft:plains" }
        let key = Key.block(canonical, projection, materials.fingerprint)
        if let product = cached(key) { return product }
        try Task.checkCancellation()
        let image = try render(canonical, projection: projection, materials: materials)
        try Task.checkCancellation()
        let product = texture(image)
        remember(product, key: key)
        return product
    }

    private func cached(_ key: Key) -> Texture? {
        state.withLock { state in
            guard var entry = state.entries[key] else { return nil }
            entry.referenced = true
            state.entries[key] = entry
            state.hits += 1
            return entry.product
        }
    }

    private func remember(_ product: Texture, key: Key) {
        state.withLock { state in
            state.builds += 1
            switch key {
            case .block: state.blocks += 1
            case .layers: state.composites += 1
            }
            let bytes = key.byteCount + product.image.pixels.count + 64
            guard countLimit > 0, bytes <= byteLimit - state.identityBytes, state.entries[key] == nil else { return }
            while state.entries.count >= countLimit || state.bytes + state.identityBytes + bytes > byteLimit { state.evict() }
            if let slot = state.free.popLast() { state.slots[slot] = key } else { state.slots.append(key) }
            state.entries[key] = Entry(product: product, bytes: bytes)
            state.bytes += bytes
        }
    }

    private func identity(_ image: RasterImage) -> UInt64 {
        let pixels = Data(image.pixels)
        return state.withLock { state in
            if let id = state.identities[pixels] { return id }
            state.identityClock &+= 1
            let id = state.identityClock
            let bytes = pixels.count + 96
            guard countLimit > 0, bytes <= byteLimit / 4 else { return id }
            if state.identities.count >= countLimit || state.identityBytes + bytes > byteLimit / 4 {
                state.identities.removeAll(keepingCapacity: true)
                state.identityBytes = 0
            }
            state.identities[pixels] = id
            state.identityBytes += bytes
            while state.bytes + state.identityBytes > byteLimit { state.evict() }
            return id
        }
    }

    private func render(_ block: MapTileKey, projection: OrthographicProjection, materials: MaterialLibrary) throws -> RasterImage {
        var states = [block.state]
        if block.coveredFluid { states.append(BlockState(name: FluidKind.of(block.state) == 2 ? "minecraft:lava" : "minecraft:water", properties: [:])) }
        let value = BlockClipboard(
            dataVersion: MinecraftTarget.dataVersion, size: SIMD3(1, states.count, 1), palette: states,
            indices: states.indices.map { UInt32($0) }, objects: block.object.map { [$0] } ?? [])
        return try OrthographicRaster.tile(
            SurfaceMesh.build(value.compactingPalette(), materials: materials, biome: block.biome),
            materials: materials, projection: projection, side: 16)
    }

    private func composite(_ layers: [RasterImage]) -> RasterImage {
        var colors = [Float](repeating: 0, count: 1024)
        for image in layers {
            for i in stride(from: 0, to: 1024, by: 4) {
                let alpha = Float(image.pixels[i + 3]) / 255
                let remaining = 1 - colors[i + 3]
                for channel in 0..<3 { colors[i + channel] += RasterColor.linear(image.pixels[i + channel]) * alpha * remaining }
                colors[i + 3] += alpha * remaining
            }
        }
        var pixels = [UInt8](repeating: 0, count: 1024)
        for i in stride(from: 0, to: 1024, by: 4) where colors[i + 3] > 0 {
            for channel in 0..<3 { pixels[i + channel] = RasterColor.encoded(colors[i + channel] / colors[i + 3]) }
            pixels[i + 3] = UInt8(clamping: Int((colors[i + 3] * 255).rounded()))
        }
        return RasterImage(width: 16, height: 16, pixels: pixels)
    }
}
