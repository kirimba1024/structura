import Concurrency
import CryptoKit
import Formats
import Foundation
import Minecraft
import WorldModel
import simd

package struct ObjectFace: Decodable, Sendable {
    package let texture: String
    package let direction: String
    package let vertices: [[Float]]
    package let tint: [UInt8]?
    package let surface: SurfaceMaterial?
    package init(texture: String, direction: String, vertices: [[Float]], tint: [UInt8]?, surface: SurfaceMaterial? = nil) {
        self.texture = texture
        self.direction = direction
        self.vertices = vertices
        self.tint = tint
        self.surface = surface
    }
}

package struct CreatureModel: Decodable, Sendable {
    package let layer: String
    package let texture: String
    package init(layer: String, texture: String) {
        self.layer = layer
        self.texture = texture
    }
}

package struct ObjectModels: Sendable {
    private struct Catalog: Decodable {
        let version: String
        let models: [String: [[[Float]]]]
        let parts: [String: ModelPart]?
        let creatures: [String: CreatureModel]
        let blocks: [String: [String: [ObjectFace]]]
    }
    package let glyphs: [UInt32: BitmapGlyph]
    package let atlas: ObjectAtlas
    package let fingerprint: Data
    package let atlasFingerprint: Data
    package let version: String
    package let creatures: [String: CreatureModel]
    package let models: [String: [[[Float]]]]
    package var parts: [String: ModelPart] = [:]
    package let blocks: [String: [String: [ObjectFace]]]
    package let bakedBlocks: [String: [String: [ObjectQuad]]]
    package let properties: [String: Set<String>]
    package var icons: [String: ObjectIcon] = [:]
    package var iconIssues: [String] = []
    package var itemTextures: [String: [String]] = [:]
    package var itemVisuals: [String: [ItemVisualModel]] = [:]
    package var villagerHats: [String: VillagerHat] = [:]
    package var animations: [String: [String: EntityAnimationDefinition]] = [:]

    package static func load(
        _ archive: ZipArchive, additionalTextures: [TexturePixels] = [], blockFallbacks: [String: TexturePixels] = [:],
        progress: @Sendable (LoadingStep) throws -> Void = { _ in }
    )
        throws -> Self
    {
        try progress(LoadingStep(title: "Creature models"))
        guard let path = AssetsResources.bundle.url(forResource: "ObjectModels", withExtension: "json") else {
            throw WorldError.invalid("Object model catalog is missing")
        }
        let data = try Data(contentsOf: path)
        let catalog = try JSONDecoder().decode(Catalog.self, from: data)
        let version = try MinecraftClient.resourceVersion(archive) ?? catalog.version
        let exactModels = version == catalog.version
        let animations = exactModels ? try EntityAnimationLibrary.load() : nil
        let poseTraits = exactModels ? try EntityPoseTraits.java1211.get() : nil
        var atlas = try ObjectAtlas.load(archive, additionalTextures: additionalTextures, blockFallbacks: blockFallbacks, progress: progress)
        try progress(LoadingStep(title: "Fonts"))
        let glyphs = try BitmapFont.load(archive, atlas: &atlas)
        let loadedIcons = try ObjectIcons.load(archive, progress: progress)
        let icons = loadedIcons.icons
        let creative = try CreativeCatalog.load(archive, version: version)
        let items = try ItemTextureModels.load(archive, atlas: atlas, tints: creative?.itemTints ?? [:], progress: progress)
        let hats = exactModels ? VillagerHat.load(archive) : (hats: [:], issues: [])
        try progress(LoadingStep(title: "Preparing object models"))
        var hash = SHA256()
        hash.update(data: Data("native-entity-head-body-and-textures-48".utf8))
        hash.update(data: data)
        if let poseTraits { hash.update(data: poseTraits.fingerprint) }
        hash.update(data: Data(atlas.pixels))
        hash.update(data: Data(version.utf8))
        hash.update(data: items.fingerprint)
        for key in atlas.tiles.keys.sorted() {
            let tile = atlas.tiles[key]!
            hash.update(data: Data("\(key):\(tile.origin):\(tile.size)\0".utf8))
        }
        for code in glyphs.keys.sorted() { hash.update(data: Data("\(code):\(glyphs[code]!)".utf8)) }
        for key in items.textures.keys.sorted() { hash.update(data: Data("\(key):\(items.textures[key]!)\0".utf8)) }
        for key in hats.hats.keys.sorted() { hash.update(data: Data("\(key):\(hats.hats[key]!.rawValue)\0".utf8)) }
        for key in icons.keys.sorted() {
            let icon = icons[key]!
            hash.update(data: Data("\(key):\(icon.width):\(icon.height):\(icon.outlined)\0".utf8))
            hash.update(data: Data(icon.pixels))
        }
        var blocks = exactModels ? catalog.blocks : [:]
        if exactModels {
            let pot = try NativePot.load()
            blocks["decorated_pot"] = ["": pot.faces]
            hash.update(data: pot.fingerprint)
        }
        blocks.removeValue(forKey: "piston_head")
        if let single = blocks["ender_chest"]?["type=single"] { blocks["ender_chest"] = ["": single] }
        var baked: [String: [String: [ObjectQuad]]] = [:]
        var properties: [String: Set<String>] = [:]
        for (name, variants) in blocks {
            properties[name] = Set(variants.keys.flatMap { $0.split(separator: ",").map { String($0.split(separator: "=")[0]) } })
            baked[name] = try variants.mapValues { faces in
                try faces.map { face in
                    guard atlas.tiles[face.texture] != nil else { throw WorldError.invalid("Object texture is missing: \(face.texture)") }
                    return bake(face, atlas: atlas)
                }
            }
        }
        let limitations =
            exactModels
            ? []
            : [
                "Minecraft \(version) block textures and models are loaded. Creature and block-entity models require \(catalog.version); their data is preserved."
            ]
        var result = Self(
            glyphs: glyphs, atlas: atlas, fingerprint: Data(hash.finalize()), version: version, creatures: exactModels ? catalog.creatures : [:],
            models: exactModels ? catalog.models : [:], parts: exactModels ? (catalog.parts ?? [:]).mapValues(ModelPart.attachedHead) : [:],
            blocks: blocks, bakedBlocks: baked, properties: properties, icons: icons, iconIssues: loadedIcons.issues + items.issues + hats.issues + limitations,
            itemTextures: items.textures)
        result.villagerHats = hats.hats
        result.animations = animations?.clips ?? [:]
        result.itemVisuals = items.visuals
        return result
    }

    package static func bake(_ face: ObjectFace, atlas: ObjectAtlas, texture: String? = nil, tint: UInt32? = nil) -> ObjectQuad {
        let vertices = face.vertices
        let color = face.tint.map { value in UInt32(value[0]) | UInt32(value[1]) << 8 | UInt32(value[2]) << 16 | 0xff00_0000 } ?? 0xffff_ffff
        return ObjectQuad(
            points: vertices.map { SIMD3($0[0], $0[1], $0[2]) },
            uv: vertices.map { atlas.uv(SIMD2($0[3], $0[4]), texture: texture ?? face.texture) }, tint: tint ?? MaterialLibrary.linearTint(color),
            surface: face.surface)
    }

    package func key(_ state: BlockState) -> String {
        let name = state.name.minecraftPath
        return (properties[name] ?? []).sorted().compactMap { key in state.properties[key].map { key + "=" + $0 } }.joined(separator: ",")
    }
    package func block(_ state: BlockState) -> [ObjectQuad]? {
        let name = state.name.minecraftPath
        return bakedBlocks[name]?[key(state)]
    }
    package init(
        glyphs: [UInt32: BitmapGlyph], atlas: ObjectAtlas, fingerprint: Data, version: String, creatures: [String: CreatureModel],
        models: [String: [[[Float]]]], parts: [String: ModelPart] = [:], blocks: [String: [String: [ObjectFace]]],
        bakedBlocks: [String: [String: [ObjectQuad]]], properties: [String: Set<String>], icons: [String: ObjectIcon] = [:], iconIssues: [String] = [],
        itemTextures: [String: [String]] = [:]
    ) {
        self.glyphs = glyphs
        self.atlas = atlas
        self.fingerprint = fingerprint
        self.version = version
        self.creatures = creatures
        self.models = models
        self.parts = parts
        self.blocks = blocks
        self.bakedBlocks = bakedBlocks
        self.properties = properties
        self.icons = icons
        self.iconIssues = iconIssues
        self.itemTextures = itemTextures
        var hash = SHA256()
        hash.update(data: Data("atlas-block-objects-1".utf8))
        var textures = Set<String>()
        for name in blocks.keys.sorted() {
            for variant in blocks[name]!.keys.sorted() {
                hash.update(data: Data("\(name)\0\(variant)\0".utf8))
                for face in blocks[name]![variant]! {
                    hash.update(data: Data("\(face.texture)\0\(face.direction)\0\(face.vertices)\0\(face.tint ?? [])\0\(face.surface?.flags ?? 0)\0".utf8))
                    textures.insert(face.texture)
                }
            }
        }
        for texture in textures.sorted() {
            hash.update(data: Data((texture + "\0").utf8))
            if let tile = atlas.tiles[texture], (1...2048).contains(atlas.width), (1...16384).contains(atlas.height),
                [tile.size.x, tile.size.y, tile.origin.x, tile.origin.y].allSatisfy({ $0.isFinite && $0.rounded() == $0 && abs($0) <= 16384 })
            {
                let width = Int(tile.size.x)
                let height = Int(tile.size.y)
                let x = Int(tile.origin.x)
                let y = Int(tile.origin.y)
                if width > 0, height > 0, x >= 0, y >= 0, x + width <= atlas.width, y + height <= atlas.height,
                    atlas.pixels.count == atlas.width * atlas.height * 4
                {
                    hash.update(data: Data("\(width):\(height)\0".utf8))
                    for row in y..<(y + height) {
                        let start = (x + row * atlas.width) * 4
                        hash.update(data: Data(atlas.pixels[start..<(start + width * 4)]))
                    }
                }
            }
        }
        atlasFingerprint = Data(hash.finalize())
    }
}
