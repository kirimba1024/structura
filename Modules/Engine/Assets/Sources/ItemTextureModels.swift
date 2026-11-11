import Concurrency
import CryptoKit
import Formats
import Foundation
import Minecraft
import WorldModel

package struct ItemTextureModels {
    package var textures: [String: [String]] = [:]
    package var visuals: [String: [ItemVisualModel]] = [:]
    package var issues: [String] = []
    package var fingerprint = Data()

    package static func load(
        _ archive: ZipArchive, atlas: ObjectAtlas, tints: [String: [UInt32]] = [:], progress: @Sendable (LoadingStep) throws -> Void = { _ in }
    ) throws -> Self {
        struct Definition {
            let model: ModelDefinition
            let special: Bool
        }
        struct Reference {
            let name: String
            let tints: [UInt32]?
        }
        let paths = archive.entries.keys.filter { path in
            let parts = path.split(separator: "/")
            return parts.count >= 4 && parts[0] == "assets" && path.hasSuffix(".json")
                && (parts[2] == "items" || parts.count >= 5 && parts[2] == "models" && parts[3] == "item")
        }.sorted {
            let a = $0.split(separator: "/")[2] == "items"
            let b = $1.split(separator: "/")[2] == "items"
            return a == b ? $0 < $1 : !a
        }
        guard paths.count <= 16_384 else { throw WorldError.invalid("Item model catalog exceeds its limit") }
        var definitions: [String: Definition] = [:]
        var result = Self()
        var hash = SHA256()
        var bytes = 0
        var grass: [UInt8]?
        for id in tints.keys.sorted() { hash.update(data: Data("\(id):\(tints[id]!)\0".utf8)) }
        func grassColor(temperature: Double = 0.5, downfall: Double = 1) throws -> UInt32 {
            if grass == nil { grass = try BiomeColors.colormap("grass", archive: archive) }
            let temperature = min(1, max(0, temperature))
            let rain = min(1, max(0, downfall)) * temperature
            let index = (Int((1 - temperature) * 255) + Int((1 - rain) * 255) * 256) * 4
            return UInt32(grass![index]) << 16 | UInt32(grass![index + 1]) << 8 | UInt32(grass![index + 2])
        }
        func read(_ path: String) throws -> Data {
            guard let data = try archive.read(path, limit: 2 << 20) else { throw WorldError.invalid("Missing item model: \(path)") }
            guard data.count <= (32 << 20) - bytes else { throw WorldError.invalid("Item model data exceeds 32 MiB") }
            bytes += data.count
            hash.update(data: Data((path + "\0").utf8))
            hash.update(data: data)
            return data
        }
        func definition(_ name: String, seen: Set<String> = []) throws -> Definition {
            let id = ResourceIdentifier(name)
            let path = "assets/\(id.namespace)/models/\(id.path).json"
            guard !id.path.isEmpty, !id.path.hasPrefix("/"), !id.path.split(separator: "/").contains(".."), seen.count < 32, !seen.contains(path) else {
                throw WorldError.invalid("Invalid or cyclic item model: \(name)")
            }
            if let ready = definitions[path] { return ready }
            var model = try JSONDecoder().decode(ModelDefinition.self, from: read(path))
            var special = model.parent.map { ResourceIdentifier($0).path == "builtin/entity" } ?? false
            if let parent = model.parent, !ResourceIdentifier(parent).path.hasPrefix("builtin/") {
                let inherited = try definition(parent, seen: seen.union([path]))
                model.textures = (inherited.model.textures ?? [:]).merging(model.textures ?? [:]) { _, child in child }
                model.display = (inherited.model.display ?? [:]).merging(model.display ?? [:]) { _, child in child }
                if model.elements == nil { model.elements = inherited.model.elements }
                if model.guiLight == nil { model.guiLight = inherited.model.guiLight }
                special = inherited.special
            }
            let value = Definition(model: model, special: special)
            definitions[path] = value
            return value
        }
        func texture(_ name: String, in textures: [String: ModelTexture]) throws -> String {
            var name = name
            var seen = Set<String>()
            while name.hasPrefix("#") || textures[name] != nil {
                let key = name.hasPrefix("#") ? String(name.dropFirst()) : name
                guard seen.count < 32, seen.insert(key).inserted, let next = textures[key]?.sprite else {
                    throw WorldError.invalid("Invalid item texture reference")
                }
                name = next
            }
            let id = ResourceIdentifier(name)
            let key = id.namespace == "minecraft" ? id.path : id.identifier
            guard atlas.tiles[key] != nil else { throw WorldError.invalid("Missing item texture: \(name)") }
            return key
        }
        func references(_ node: [String: Any], depth: Int = 0) throws -> [Reference] {
            guard depth < 32 else { throw WorldError.invalid("Item definition is too deeply nested") }
            let kind = ResourceIdentifier(node["type"] as? String ?? "").identifier
            switch kind {
            case "minecraft:model":
                guard let name = node["model"] as? String else { return [] }
                let colors = try (node["tints"] as? [[String: Any]])?.map { tint -> UInt32 in
                    if ResourceIdentifier(tint["type"] as? String ?? "").identifier == "minecraft:grass" {
                        return try grassColor(temperature: tint["temperature"] as? Double ?? 0.5, downfall: tint["downfall"] as? Double ?? 1)
                    }
                    let value = tint["value"] as? NSNumber ?? tint["default"] as? NSNumber
                    return value.map { UInt32(truncatingIfNeeded: $0.int64Value) & 0x00ff_ffff } ?? 0xffffff
                }
                return [Reference(name: name, tints: colors)]
            case "minecraft:special": return (node["base"] as? String).map { [Reference(name: $0, tints: nil)] } ?? []
            case "minecraft:condition": return try references(node["on_false"] as? [String: Any] ?? [:], depth: depth + 1)
            case "minecraft:range_dispatch", "minecraft:select":
                let alternatives = node[kind == "minecraft:select" ? "cases" : "entries"] as? [[String: Any]] ?? []
                if node["property"] as? String == "minecraft:display_context",
                    let gui = alternatives.first(where: { ($0["when"] as? String == "gui") || ($0["when"] as? [String])?.contains("gui") == true })?["model"]
                        as? [String: Any]
                {
                    return try references(gui, depth: depth + 1)
                }
                return try references(node["fallback"] as? [String: Any] ?? alternatives.first?["model"] as? [String: Any] ?? [:], depth: depth + 1)
            case "minecraft:composite": return try (node["models"] as? [[String: Any]] ?? []).prefix(8).flatMap { try references($0, depth: depth + 1) }
            case "minecraft:empty": return []
            default: throw WorldError.invalid("Unsupported item definition: \(kind)")
            }
        }
        for (index, path) in paths.enumerated() {
            try progress(LoadingStep(title: "Item models", completed: index, total: paths.count))
            let parts = path.split(separator: "/")
            let modern = parts[2] == "items"
            let name = String(parts.dropFirst(modern ? 3 : 4).joined(separator: "/").dropLast(5))
            let id = String(parts[1]) + ":" + name
            do {
                let models: [Reference]
                if modern {
                    guard let json = try JSONSerialization.jsonObject(with: read(path)) as? [String: Any] else {
                        throw WorldError.invalid("Invalid item definition")
                    }
                    models = try references(json["model"] as? [String: Any] ?? [:])
                } else {
                    models = [Reference(name: String(parts[1]) + ":item/" + name, tints: nil)]
                }
                let visuals = try models.map { reference -> ItemVisualModel in
                    let value = try definition(reference.name)
                    let model = value.model
                    let textures = model.textures ?? [:]
                    let layers = try (0..<5).compactMap { index in try textures["layer\(index)"].map { try texture($0.sprite, in: textures) } }
                    guard (model.elements?.count ?? 0) <= 256 else { throw WorldError.invalid("Item model has too many elements") }
                    var resolved: [String: String] = [:]
                    for name in Set((model.elements ?? []).flatMap { $0.faces.values.map(\.texture) }) {
                        resolved[name] = try texture(name, in: textures)
                    }
                    var colors = reference.tints ?? tints[id] ?? []
                    if reference.tints == nil, tints[id] != nil, BiomeColors.kind(BlockState(name: id, properties: [:])) == 0 {
                        colors = Array(repeating: try grassColor(), count: max(1, colors.count))
                    }
                    hash.update(data: Data("gui-colors:\(id):\(colors)\0".utf8))
                    return ItemVisualModel(
                        layers: layers, elements: model.elements ?? [], textures: resolved,
                        transform: model.display?["gui"] ?? ItemGUITransform(), frontLight: model.guiLight.map { $0 == "front" } ?? !layers.isEmpty,
                        special: value.special, tints: colors, transforms: model.display ?? [:])
                }
                let layers = visuals.flatMap(\.layers)
                if !layers.isEmpty { result.textures[id] = Array(layers.prefix(8)) }
                result.visuals[id] = visuals
            } catch is CancellationError { throw CancellationError() } catch { result.issues.append("Item model \(id): \(error.localizedDescription)") }
        }
        result.fingerprint = Data(hash.finalize())
        try progress(LoadingStep(title: "Item models", completed: paths.count, total: paths.count))
        return result
    }
}
