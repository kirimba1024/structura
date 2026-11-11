import Assets
import Foundation
import Meshing
import Voxel

package struct MapTextureBuilder {
    package let cache: MapTileCache
    package let projection: OrthographicProjection
    package let materials: MaterialLibrary
    private var ids: [[MapTileKey]: UInt16] = [:]
    private var composites: [[UInt16]: UInt16] = [:]
    private var images: [UInt64: UInt16] = [:]
    private var pixels: [Data: UInt16] = [:]
    private var textures: [MapTileCache.Texture] = []
    package var tiles: [RasterImage] { textures.map(\.image) }

    package init(cache: MapTileCache, projection: OrthographicProjection, materials: MaterialLibrary) {
        self.cache = cache
        self.projection = projection
        self.materials = materials
    }

    package mutating func index(_ blocks: [MapTileKey]) throws -> UInt16 {
        guard !blocks.isEmpty else { return 0 }
        if let id = ids[blocks] { return id }
        let id = index(try cache.texture(blocks, projection: projection, materials: materials))
        ids[blocks] = id
        return id
    }

    package mutating func composite(_ layers: [UInt16]) throws -> UInt16 {
        guard !layers.isEmpty, layers.allSatisfy({ $0 > 0 }) else { return 0 }
        if layers.count == 1 { return layers[0] }
        if let id = composites[layers] { return id }
        let id = index(try cache.texture(layers.map { textures[Int($0) - 1] }))
        composites[layers] = id
        return id
    }

    package mutating func index(_ image: RasterImage) -> UInt16 {
        index(cache.texture(image))
    }

    private mutating func index(_ texture: MapTileCache.Texture) -> UInt16 {
        if let id = images[texture.identity] { return id }
        let bytes = Data(texture.image.pixels)
        if let id = pixels[bytes] {
            images[texture.identity] = id
            return id
        }
        guard textures.count < 16384 else { return 0 }
        textures.append(texture)
        let id = UInt16(textures.count)
        pixels[bytes] = id
        images[texture.identity] = id
        return id
    }

    package func coversCell(_ id: UInt16) -> Bool {
        guard id > 0, Int(id) <= textures.count else { return false }
        return textures[Int(id) - 1].opaque
    }

    package func image(_ id: UInt16) -> RasterImage { textures[Int(id) - 1].image }
}

package struct MapTextureLayers {
    package init() {}
    package private(set) var indices: [UInt16] = []
    private var alpha: [Float] = []

    package mutating func append(_ id: UInt16, builder: MapTextureBuilder) -> Bool {
        indices.append(id)
        guard id > 0 else { return false }
        if builder.coversCell(id) { return true }
        let pixels = builder.image(id).pixels
        if alpha.isEmpty { alpha = [Float](repeating: 0, count: 256) }
        var covered = true
        for i in alpha.indices {
            let remaining = 1 - alpha[i]
            alpha[i] += Float(pixels[i * 4 + 3]) / 255 * remaining
            if (alpha[i] * 255).rounded() < 255 { covered = false }
        }
        return covered
    }
}
