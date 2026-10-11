import Concurrency
import WorldModel
import Foundation
import CryptoKit
import simd

struct ObjectFace: Decodable, Sendable {
    let texture: String
    let direction: String
    let vertices: [[Float]]
    let tint: [UInt8]?
}

struct CreatureModel: Decodable, Sendable {
    let layer: String
    let texture: String
}

struct ObjectModels: Sendable {
    private struct Catalog: Decodable {
        let version: String
        let models: [String:[[[Float]]]]
        let parts: [String:ModelPart]?
        let creatures: [String:CreatureModel]
        let blocks: [String:[String:[ObjectFace]]]
    }
    let glyphs: [UInt32: BitmapGlyph]
    let atlas: ObjectAtlas
    let fingerprint: Data
    let version: String
    let creatures: [String:CreatureModel]
    let models: [String:[[[Float]]]]
    var parts: [String:ModelPart] = [:]
    let blocks: [String:[String:[ObjectFace]]]
    let bakedBlocks: [String:[String:[ObjectQuad]]]
    let properties: [String:Set<String>]
    var icons: [String:ObjectIcon] = [:]
    var iconIssues: [String] = []

    static func load(_ archive: ZipArchive,progress: @Sendable (LoadingStep) throws -> Void = { _ in }) throws -> Self {
        try progress(LoadingStep(title: "Creature models"))
        guard let path = Bundle.module.url(forResource: "ObjectModels",withExtension: "json") else {
            throw WorldError.invalid("Object model catalog is missing")
        }
        let data = try Data(contentsOf: path), catalog = try JSONDecoder().decode(Catalog.self,from: data)
        let version = try MinecraftClient.resourceVersion(archive) ?? catalog.version
        let exactModels = version == catalog.version
        var atlas = try ObjectAtlas.load(archive,progress: progress)
        try progress(LoadingStep(title: "Fonts"))
        let glyphs = try BitmapFont.load(archive,atlas: &atlas)
        let loadedIcons = try ObjectIcons.load(archive,progress: progress)
        let icons = loadedIcons.icons
        try progress(LoadingStep(title: "Preparing object models"))
        var hash = SHA256(); hash.update(data: Data("articulated-head-and-single-sided-models-2".utf8)); hash.update(data: data); hash.update(data: Data(atlas.pixels))
        hash.update(data: Data(version.utf8))
        for key in atlas.tiles.keys.sorted() {
            let tile = atlas.tiles[key]!
            hash.update(data: Data("\(key):\(tile.origin):\(tile.size)\0".utf8))
        }
        for code in glyphs.keys.sorted() { hash.update(data: Data("\(code):\(glyphs[code]!)".utf8)) }
        for key in icons.keys.sorted() {
            let icon = icons[key]!
            hash.update(data: Data("\(key):\(icon.width):\(icon.height):\(icon.outlined)\0".utf8))
            hash.update(data: Data(icon.pixels))
        }
        var baked: [String:[String:[ObjectQuad]]] = [:], properties: [String:Set<String>] = [:]
        for (name,variants) in exactModels ? catalog.blocks : [:] {
            properties[name] = Set(variants.keys.flatMap { $0.split(separator: ",").map { String($0.split(separator: "=")[0]) } })
            baked[name] = try variants.mapValues { faces in try faces.map { face in
                guard atlas.tiles[face.texture] != nil else { throw WorldError.invalid("Object texture is missing: \(face.texture)") }
                return bake(face,atlas: atlas)
            } }
        }
        let limitations = exactModels ? [] : ["Minecraft \(version) block textures and models are loaded. Creature and block-entity models require \(catalog.version); their data is preserved."]
        return Self(glyphs: glyphs,atlas: atlas,fingerprint: Data(hash.finalize()),version: version,creatures: exactModels ? catalog.creatures : [:],
                    models: exactModels ? catalog.models : [:],parts: exactModels ? (catalog.parts ?? [:]).mapValues(ModelPart.attachedHead) : [:],
                    blocks: exactModels ? catalog.blocks : [:],bakedBlocks: baked,properties: properties,icons: icons,iconIssues: loadedIcons.issues+limitations)
    }

    static func bake(_ face: ObjectFace,atlas: ObjectAtlas,texture: String? = nil,tint: UInt32? = nil) -> ObjectQuad {
        let vertices = face.vertices
        let color = face.tint.map { value in UInt32(value[0]) | UInt32(value[1])<<8 | UInt32(value[2])<<16 | 0xff000000 } ?? 0xffffffff
        return ObjectQuad(points: vertices.map { SIMD3($0[0],$0[1],$0[2]) },
            uv: vertices.map { atlas.uv(SIMD2($0[3],$0[4]),texture: texture ?? face.texture) },tint: tint ?? MaterialLibrary.linearTint(color))
    }

    func key(_ state: BlockState) -> String {
        let name = state.name.minecraftPath
        return (properties[name] ?? []).sorted().compactMap { key in state.properties[key].map { key+"="+$0 } }.joined(separator: ",")
    }
    func block(_ state: BlockState) -> [ObjectQuad]? {
        let name = state.name.minecraftPath
        return bakedBlocks[name]?[key(state)]
    }
}
