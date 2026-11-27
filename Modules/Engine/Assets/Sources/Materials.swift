import Concurrency
import CoreGraphics
import CryptoKit
import Formats
import Foundation
import ImageIO
import Minecraft
import RenderStyle
import Synchronization
import WorldModel

package struct TexturePixels: Sendable {
    package static let side = 16
    package static let pixelCount = side * side
    package static let rowBytes = side * 4
    package static let byteCount = rowBytes * side
    package static let mipLevels = side.trailingZeroBitCount + 1
    package let name: String
    package let rgba: [UInt8]
    package init(name: String, rgba: [UInt8]) {
        self.name = name
        self.rgba = rgba
    }
}

package typealias MaterialKind = RenderMaterialKind

package struct BlockMaterial: Sendable {
    package let faces: [UInt16]
    package let tint: UInt32
    package let kind: MaterialKind
    package let surface: BlockSurface
    package var isOpaque: Bool { kind == .opaque }
    package var isCross: Bool { kind == .cross }
    package init(faces: [UInt16], tint: UInt32, kind: MaterialKind, surface: BlockSurface? = nil) {
        self.faces = faces
        self.tint = tint
        self.kind = kind
        self.surface = surface ?? .legacy(kind)
    }
}

package struct MaterialLibrary: Sendable {
    private final class MaterialCache: Sendable {
        let values = Mutex<[BlockState: BlockMaterial]>([:])
    }
    private let materialCache = MaterialCache()
    package var cachedMaterialCount: Int { materialCache.values.withLock { $0.count } }
    private let textureAverages: [SIMD3<Double>]
    package let identity = UUID()
    package static let textureLayerLimit = 2048
    package static let grassTint = linearTint(0xff43_956a)
    package let textures: [TexturePixels]
    package let biomes: BiomeColors?
    package let animations: [TextureAnimation]
    package let layers: [String: UInt16]
    package let fingerprint: Data
    package let atlasFingerprint: Data
    package let models: BlockModels?
    package let objects: ObjectModels?
    package let guide: ResourceGuide?
    package let creativeCatalog: CreativeCatalog?
    package let resourceIssues: [String]
    package let atmosphere: AtmosphereResources
    package let sourceArchives: [URL]
    package let portals: PortalResources?
    package let surfaceRules: BlockRenderRules?
    package let blockCatalog: Result<BlockCatalog, Error>

    package init(
        textures: [TexturePixels], layers: [String: UInt16], models: BlockModels? = nil, objects: ObjectModels? = nil,
        animations: [TextureAnimation] = [], biomes: BiomeColors? = nil, guide: ResourceGuide? = nil, resourceIssues: [String] = [],
        atmosphere: AtmosphereResources = AtmosphereResources(), sourceArchives: [URL] = [], portals: PortalResources? = nil,
        creativeCatalog: CreativeCatalog? = nil, surfaceRules: BlockRenderRules? = nil, blockCatalog: Result<BlockCatalog, Error> = BlockCatalog.shared
    ) {
        let catalogIssues: [String]
        if case .failure(let error) = blockCatalog { catalogIssues = ["Block catalog: " + error.localizedDescription] } else { catalogIssues = [] }
        self.guide = guide
        self.creativeCatalog = creativeCatalog
        self.sourceArchives = sourceArchives
        self.resourceIssues = resourceIssues + (guide?.issues ?? []) + (objects?.iconIssues ?? []) + atmosphere.issues + catalogIssues
        self.atmosphere = atmosphere
        self.portals = portals
        self.surfaceRules = surfaceRules
        self.blockCatalog = blockCatalog
        self.biomes = biomes
        self.animations = animations
        self.textures = textures
        self.layers = layers
        self.models = models
        self.objects = objects
        textureAverages = textures.map { texture in
            var rgb = SIMD3<Double>.zero
            var count = 0.0
            for i in stride(from: 0, to: texture.rgba.count, by: 4) where texture.rgba[i + 3] > 0 {
                rgb += SIMD3(Double(texture.rgba[i]), Double(texture.rgba[i + 1]), Double(texture.rgba[i + 2]))
                count += 1
            }
            return rgb / max(1, count)
        }
        var hash = SHA256()
        hash.update(data: Data("versioned-surface-materials-and-neighbors-8-fluid-flow".utf8))
        var terrain = SHA256()
        terrain.update(data: Data("atlas-surface-materials-4-fluid-flow".utf8))
        func update(_ data: Data) {
            hash.update(data: data)
            terrain.update(data: data)
        }
        if let surfaceRules { update(surfaceRules.fingerprint) }
        switch blockCatalog {
        case .success(let catalog): update(catalog.fingerprint)
        case .failure: update(Data("unavailable-block-catalog".utf8))
        }
        for tile in textures {
            update(Data((tile.name + "\0").utf8))
            update(Data(tile.rgba))
        }
        for name in layers.keys.sorted() { update(Data("\(name):\(layers[name]!)\0".utf8)) }
        for animation in animations { update(Data("\(animation.base):\(animation.frames):\(animation.durations):\(animation.interpolate)".utf8)) }
        if let models { update(models.fingerprint) }
        if let objects {
            hash.update(data: objects.fingerprint)
            terrain.update(data: objects.atlasFingerprint)
        }
        for entry in guide?.entries.sorted(by: { $0.id < $1.id }) ?? [] {
            let tags = entry.tags(for: "block")
            if !tags.isEmpty { update(Data((["block-tags", entry.id] + tags.sorted()).joined(separator: "\0").appending("\0").utf8)) }
        }
        if let aliases = creativeCatalog?.blockItems {
            for id in aliases.keys.sorted() { hash.update(data: Data("icon:\(id):\(aliases[id]!)\0".utf8)) }
        }
        if let biomes { for key in biomes.entries.keys.sorted() { update(Data("\(key):\(biomes.entries[key]!)".utf8)) } }
        if let portals {
            update(Data(portals.originalTextureNames.sorted().joined(separator: "\0").utf8))
            for image in [portals.sky, portals.surface] {
                update(Data("portal:\(image.width):\(image.height)\0".utf8))
                update(Data(image.pixels))
            }
        }
        for key in atmosphere.biomes.keys.sorted() {
            let biome = atmosphere.biomes[key]!
            hash.update(data: Data("weather:\(key):\(biome.temperature):\(biome.precipitation):\(biome.frozen)".utf8))
        }
        fingerprint = Data(hash.finalize())
        atlasFingerprint = Data(terrain.finalize())
    }

    package static func load(from jar: URL, packs: [URL] = [], progress: @Sendable (LoadingStep) throws -> Void = { _ in }) throws -> Self {
        let blockCatalog = try BlockCatalog.shared.get()
        try progress(LoadingStep(title: "Reading resource packs"))
        let archive = try ZipArchive(url: jar, packs: packs)
        let version = try MinecraftClient.resourceVersion(archive) ?? MinecraftClient.preferredVersion
        let surfaceRules = try BlockRenderRules.load(version: version)
        let creativeCatalog = try CreativeCatalog.load(archive, version: version)
        let names = archive.entries.keys.compactMap { path in
            BlockResource.identifier(path, category: "textures/block", suffix: ".png").map { (path, $0) }
        }.sorted { $0.0 < $1.0 }
        var missing = [UInt8](repeating: 255, count: TexturePixels.byteCount)
        for z in 0..<TexturePixels.side {
            for x in 0..<TexturePixels.side {
                let i = (x + TexturePixels.side * z) * 4
                missing[i + 1] = 0
                if ((x / 4) + (z / 4)) % 2 == 0 {
                    missing[i] = 0
                    missing[i + 2] = 0
                }
            }
        }
        var textures = [TexturePixels(name: "missing", rgba: missing)]
        var layers: [String: UInt16] = [:]
        guard names.count < textureLayerLimit else { throw WorldError.invalid("Resource pack exceeds the initial texture-array capacity") }
        var animations: [TextureAnimation] = []
        var resourceIssues: [String] = []
        var blockFallbacks: [String: TexturePixels] = [:]
        for (index, entry) in names.enumerated() {
            try progress(LoadingStep(title: "Block textures", completed: index, total: names.count))
            let (name, identifier) = entry
            let key = BlockResource.layerKey(identifier)
            do {
                guard let png = try archive.read(name) else { throw WorldError.invalid("Block texture is missing") }
                let decoded = try BlockTextureLoader.load(png, metadata: archive.read(name + ".mcmeta"), name: key, base: textures.count) {
                    try progress(LoadingStep(title: "Block textures", completed: index, total: names.count))
                }
                layers[key] = UInt16(textures.count)
                textures += decoded.textures
                if let animation = decoded.animation { animations.append(animation) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                layers[key] = 0
                blockFallbacks[name] = textures[0]
                resourceIssues.append("Replaced block texture \(name) with the missing-texture pattern: \(error.localizedDescription)")
            }
            guard textures.count <= textureLayerLimit else { throw WorldError.invalid("Animated textures exceed the Metal texture-array capacity") }
        }
        try progress(LoadingStep(title: "Block textures", completed: names.count, total: names.count))
        let portals: PortalResources?
        do { portals = try PortalResources.load(archive) } catch {
            portals = nil
            resourceIssues.append(error.localizedDescription)
        }
        let portalTextures = portals?.textures ?? []
        if !portalTextures.isEmpty {
            for texture in portalTextures {
                layers[texture.name] = UInt16(textures.count)
                textures.append(texture)
            }
            guard textures.count <= textureLayerLimit else { throw WorldError.invalid("Portal textures exceed the Metal texture-array capacity") }
        }
        let opaque = Set(
            textures.indices.filter { i in stride(from: 3, to: textures[i].rgba.count, by: 4).allSatisfy { textures[i].rgba[$0] == 255 } }.map(UInt16.init))
        let translucent = Set(
            textures.indices.filter { i in stride(from: 3, to: textures[i].rgba.count, by: 4).contains { (1..<255).contains(textures[i].rgba[$0]) } }.map(
                UInt16.init))
        let loader = BlockModelLoader(layers: layers, opaque: opaque, translucent: translucent) { try archive.read($0) }
        let models = try loader.load(
            states: archive.entries.keys.filter { BlockResource.identifier($0, category: "blockstates", suffix: ".json") != nil }, progress: progress)
        if let surfaceRules {
            let unknown = surfaceRules.unsupportedModels(models.rules.keys)
            if !unknown.isEmpty {
                resourceIssues.append(
                    "Surface appearance is approximate for \(unknown.count) blocks without verified rules for Minecraft \(surfaceRules.version): \(unknown.prefix(5).joined(separator: ", ")). Loaded models and data are kept."
                )
            }
        } else {
            resourceIssues.append(
                "Native surface rules are unavailable for Minecraft \(version). Surface appearance uses the loaded models and may differ from the game; data is kept."
            )
        }
        let objects = try ObjectModels.load(archive, additionalTextures: portalTextures, blockFallbacks: blockFallbacks, progress: progress)
        try progress(LoadingStep(title: "Biome colors"))
        let biomes = try BiomeColors.load(archive)
        try progress(LoadingStep(title: "Finalizing resources"))
        if creativeCatalog == nil {
            resourceIssues.append("Creative categories are unavailable for Minecraft \(version); resources remain searchable by name and ID")
        }
        return Self(
            textures: textures, layers: layers, models: models, objects: objects, animations: animations, biomes: biomes,
            guide: try ResourceGuide.load(archive, recipeArchives: [jar] + packs), resourceIssues: resourceIssues,
            atmosphere: try AtmosphereResources.load(archive), sourceArchives: [jar] + packs, portals: portals, creativeCatalog: creativeCatalog,
            surfaceRules: surfaceRules, blockCatalog: .success(blockCatalog))
    }

    package func isAnimatedTexture(_ layer: Int) -> Bool {
        animations.contains { $0.base == layer }
            || portals != nil
                && (layers[PortalResources.textureName].map(Int.init) == layer || layers[PortalResources.gatewayTextureName].map(Int.init) == layer)
    }

    package func averageColor(for state: BlockState, face: Int = 3, tint override: UInt32? = nil) -> SIMD4<UInt8> {
        let state = LegacyBlockContext.displayState(state) ?? state
        let material = material(state)
        let faces = models?.groups(for: state)?.flatMap { $0.choices.first?.model.faces ?? [] } ?? []
        let modelFace = faces.first { $0.direction == face } ?? faces.first
        let layer = Int(modelFace?.texture ?? material.faces[face])
        guard layer < textures.count else { return SIMD4(255, 0, 255, 255) }
        var rgb = textureAverages[layer]
        let tint: UInt32
        if modelFace?.tinted == false {
            tint = 0xffff_ffff
        } else if let override {
            tint = override
        } else if state.name == "minecraft:grass_block" {
            tint = Self.grassTint
        } else {
            tint = material.tint
        }
        for channel in 0..<3 { rgb[channel] *= pow(Double((tint >> (channel * 8)) & 255) / 255, 1 / 2.2) }
        return SIMD4(UInt8(clamping: Int(rgb.x)), UInt8(clamping: Int(rgb.y)), UInt8(clamping: Int(rgb.z)), 255)
    }

    package func paletteColors(_ palette: [BlockState]) -> [String: SIMD3<Double>] {
        Dictionary(
            uniqueKeysWithValues: palette.map { state in
                let c = averageColor(for: state)
                return (state.identifier, SIMD3(Double(c.x) / 255, Double(c.y) / 255, Double(c.z) / 255))
            })
    }

    package func material(_ state: BlockState) -> BlockMaterial {
        let state = LegacyBlockContext.displayState(state) ?? state
        if let value = materialCache.values.withLock({ $0[state] }) { return value }
        let value = resolvedMaterial(state)
        materialCache.values.withLock {
            if $0.count >= 8192 { $0.removeAll(keepingCapacity: true) }
            $0[state] = value
        }
        return value
    }

    private func resolvedMaterial(_ state: BlockState) -> BlockMaterial {
        let identifier = ResourceIdentifier(state.name)
        guard identifier.namespace == "minecraft" else {
            let layer = layers[identifier.identifier] ?? 0
            return BlockMaterial(faces: Array(repeating: layer, count: 6), tint: 0xffff_ffff, kind: .opaque)
        }
        let name = identifier.path
        func layer(_ key: String) -> UInt16 { layers[key] ?? 0 }
        var side = name
        var top = name
        var bottom = name
        var tint: UInt32 = 0xffff_ffff
        var kind: MaterialKind = .opaque
        if name == "snow_block" {
            side = "snow"
            top = side
            bottom = side
        }
        if name == "grass_block" {
            side = "grass_block_side"
            top = "grass_block_top"
            bottom = "dirt"
        }
        if name == "mycelium" || name == "podzol" {
            side = name + "_side"
            top = name + "_top"
            bottom = "dirt"
        }
        if name.hasSuffix("_log") || name.hasSuffix("_stem") {
            top = name + "_top"
            bottom = top
        }
        if name.hasSuffix("_leaves") {
            kind = .cutout
            tint = name == "birch_leaves" ? 0xff5f_a780 : name == "spruce_leaves" ? 0xff61_9980 : 0xff3b_923e
            if name == "cherry_leaves" || name == "azalea_leaves" || name == "flowering_azalea_leaves" { tint = 0xffff_ffff }
        }
        if name == "water" || name == "bubble_column" {
            side = layers["water_flow"] != nil ? "water_flow" : "water_still"
            top = "water_still"
            bottom = top
            tint = 0xffe4_6e3f
            kind = .translucent
        }
        if name == "lava" {
            side = layers["lava_flow"] != nil ? "lava_flow" : "lava_still"
            top = "lava_still"
            bottom = top
        }
        if name.contains("glass") || name == "ice" { kind = .translucent }

        if name == "redstone_wire" {
            let power = Float(min(15, max(0, Int(state.properties["power"] ?? "0") ?? 0))) / 15
            let red = power * 0.6 + (power > 0 ? 0.4 : 0.3)
            let green = max(0, power * power * 0.7 - 0.5)
            tint = 0xff00_0000 | UInt32((red * 255).rounded()) | UInt32((green * 255).rounded()) << 8
        }
        if name == "melon_stem" || name == "pumpkin_stem" {
            let age = UInt32(min(7, max(0, Int(state.properties["age"] ?? "0") ?? 0)))
            tint = 0xff00_0000 | age * 32 | (255 - age * 8) << 8 | age * 4 << 16
        }
        if name == "attached_melon_stem" || name == "attached_pumpkin_stem" { tint = 0xff00_c7e0 }
        if name == "lily_pad" { tint = 0xff30_8020 }
        if name == "water_cauldron" { tint = 0xffe4_6e3f }

        if BlockTraits(state, guide: guide).crossPlant {
            kind = .cross
            if name.contains("grass") || name.contains("fern") || name == "vine" { tint = 0xff42_9c61 }
            if state.properties["half"] == "upper", layers[name + "_top"] != nil {
                side = name + "_top"
            } else if layers[name + "_bottom"] != nil {
                side = name + "_bottom"
            }
            top = side
            bottom = side
        }
        if layers[side] == nil {
            let stem = name.replacingOccurrences(of: "_stairs", with: "").replacingOccurrences(of: "_slab", with: "").replacingOccurrences(
                of: "_wall", with: "")
            for candidate in [stem, stem + "s", stem + "_planks", name + "_side", name + "_top"] where layers[candidate] != nil {
                side = candidate
                top = candidate
                bottom = candidate
                break
            }
        }
        let native = surfaceRules?.rules[state.name]?.surface
        let fluid = ["water", "bubble_column", "lava"].contains(name)
        if !fluid, kind != .cross, let native { kind = native.kind }
        return BlockMaterial(
            faces: [layer(side), layer(side), layer(bottom), layer(top), layer(side), layer(side)], tint: Self.linearTint(tint), kind: kind,
            surface: fluid ? .legacy(kind) : native)
    }

    package static func linearTint(_ color: UInt32) -> UInt32 {
        var result: UInt32 = 0xff00_0000
        for shift in [0, 8, 16] {
            let channel = Double((color >> shift) & 255) / 255
            let linear = channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            result |= UInt32((linear * 255).rounded()) << shift
        }
        return result
    }

}
