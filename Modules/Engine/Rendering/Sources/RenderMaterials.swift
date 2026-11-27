import Assets
import Foundation
import Meshing
import Metal
import Synchronization
import WorldModel

package final class RenderMaterialStore: Sendable {
    private struct Key: Hashable {
        let device: UInt64
        let materials: UUID
    }
    private struct Entry {
        weak var value: RenderMaterials?
    }
    private let entries = Mutex<[Key: Entry]>([:])

    package init() {}

    func resources(device: any MTLDevice, materials: MaterialLibrary) throws -> RenderMaterials {
        try entries.withLock { entries in
            entries = entries.filter { $0.value.value != nil }
            let key = Key(device: device.registryID, materials: materials.identity)
            if let current = entries[key]?.value { return current }
            let ready = try RenderMaterials(device: device, materials: materials)
            entries[key] = Entry(value: ready)
            return ready
        }
    }
}

package final class RenderMaterials: @unchecked Sendable {
    let texture: any MTLTexture
    let blendMipTexture: any MTLTexture
    let blendMipmapLayers: [UInt32]
    let objectTexture: any MTLTexture
    let portalSky: any MTLTexture
    let portalSurface: any MTLTexture
    let models: any MTLBuffer
    let modelCount: Int
    let modelMargin: Float

    init(device: any MTLDevice, materials: MaterialLibrary) throws {
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2DArray
        descriptor.pixelFormat = .rgba8Unorm_srgb
        descriptor.width = TexturePixels.side
        descriptor.height = TexturePixels.side
        descriptor.mipmapLevelCount = TexturePixels.mipLevels
        descriptor.arrayLength = materials.textures.count
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Metal texture allocation failed") }
        for (layer, tile) in materials.textures.enumerated() {
            for (level, pixels) in TextureMipmaps.build(tile.rgba, preserveCoverage: true).enumerated() {
                let width = TexturePixels.side >> level
                pixels.withUnsafeBytes {
                    texture.replace(
                        region: MTLRegionMake2D(0, 0, width, width), mipmapLevel: level, slice: layer, withBytes: $0.baseAddress!, bytesPerRow: width * 4,
                        bytesPerImage: width * width * 4)
                }
            }
        }
        self.texture = texture
        let blended = materials.textures.indices.filter {
            let tile = materials.textures[$0]
            return tile.name != PortalResources.textureName && tile.name != PortalResources.gatewayTextureName && TextureMipmaps.hasCutoutAlpha(tile.rgba)
        }
        var layers = [UInt32](repeating: 0, count: materials.textures.count)
        if blended.isEmpty {
            blendMipTexture = texture
        } else {
            descriptor.arrayLength = blended.count
            guard let blendTexture = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Metal blend mipmap allocation failed") }
            for (layer, source) in blended.enumerated() {
                layers[source] = UInt32(layer + 1)
                for (level, pixels) in TextureMipmaps.build(materials.textures[source].rgba, preserveCoverage: false).enumerated() {
                    let width = TexturePixels.side >> level
                    pixels.withUnsafeBytes {
                        blendTexture.replace(
                            region: MTLRegionMake2D(0, 0, width, width), mipmapLevel: level, slice: layer, withBytes: $0.baseAddress!, bytesPerRow: width * 4,
                            bytesPerImage: width * width * 4)
                    }
                }
            }
            blendMipTexture = blendTexture
        }
        blendMipmapLayers = layers
        let atlas = materials.objects?.atlas
        let objectDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb, width: atlas?.width ?? 1, height: atlas?.height ?? 1, mipmapped: false)
        objectDescriptor.storageMode = .shared
        objectDescriptor.usage = .shaderRead
        guard let objectTexture = device.makeTexture(descriptor: objectDescriptor) else { throw WorldError.invalid("Metal object atlas allocation failed") }
        if let atlas {
            atlas.pixels.withUnsafeBytes {
                objectTexture.replace(
                    region: MTLRegionMake2D(0, 0, atlas.width, atlas.height), mipmapLevel: 0,
                    withBytes: $0.baseAddress!, bytesPerRow: atlas.width * 4)
            }
        }
        self.objectTexture = objectTexture
        func portalTexture(_ image: EnvironmentImage?) throws -> any MTLTexture {
            guard let image else { return objectTexture }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: image.width, height: image.height, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Metal portal texture allocation failed") }
            image.pixels.withUnsafeBytes {
                texture.replace(
                    region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: image.width * 4)
            }
            return texture
        }
        portalSky = try portalTexture(materials.portals?.sky)
        portalSurface = try portalTexture(materials.portals?.surface)
        let shapes = materials.models?.quads ?? []
        guard let models = device.makeBuffer(length: max(1, shapes.count) * MemoryLayout<ModelQuad>.stride, options: .storageModeShared) else {
            throw WorldError.invalid("Metal model allocation failed")
        }
        if !shapes.isEmpty { shapes.withUnsafeBytes { models.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        self.models = models
        modelCount = shapes.count
        modelMargin = shapes.reduce(Float(0)) { margin, quad in
            [quad.p0, quad.p1, quad.p2, quad.p3].reduce(margin) { value, p in max(value, -p.x, -p.y, -p.z, p.x - 1, p.y - 1, p.z - 1) }
        }
    }
}
