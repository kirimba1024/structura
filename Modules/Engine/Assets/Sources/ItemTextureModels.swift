import Concurrency
import Formats
import Minecraft
import WorldModel
import Foundation

package struct ItemTextureModels {
    package var textures: [String:[String]] = [:]
    package var issues: [String] = []

    package static func load(_ archive: ZipArchive,atlas: ObjectAtlas,progress: @Sendable (LoadingStep) throws -> Void = { _ in }) throws -> Self {
        let prefix = "assets/minecraft/models/item/",modern = "assets/minecraft/items/"
        let paths = archive.entries.keys.filter { ($0.hasPrefix(prefix) || $0.hasPrefix(modern)) && $0.hasSuffix(".json") }.sorted {
            if $0.hasPrefix(modern) != $1.hasPrefix(modern) { return $1.hasPrefix(modern) }
            return $0 < $1
        }
        guard paths.count <= 16_384 else { throw WorldError.invalid("Item model catalog exceeds its limit") }
        var definitions: [String:[String:ModelTexture]] = [:],result = Self()
        func definition(_ name: String,seen: Set<String> = []) throws -> [String:ModelTexture] {
            let id = ResourceIdentifier(name),path = "assets/\(id.namespace)/models/\(id.path).json"
            guard !id.path.isEmpty,!id.path.hasPrefix("/"),!id.path.split(separator: "/").contains(".."),seen.count < 32,!seen.contains(path) else {
                throw WorldError.invalid("Invalid or cyclic item model: \(name)")
            }
            if let ready = definitions[path] { return ready }
            guard let data = try archive.read(path,limit: 2 << 20) else { throw WorldError.invalid("Missing item model: \(name)") }
            let model = try JSONDecoder().decode(ModelDefinition.self,from: data)
            let inherited = try model.parent.flatMap { $0.contains("builtin/") ? nil : try definition($0,seen: seen.union([path])) } ?? [:]
            let textures = inherited.merging(model.textures ?? [:]) { _,child in child }
            definitions[path] = textures
            return textures
        }
        func layers(_ name: String) throws -> [String] {
            let textures = try definition(name)
            return try (0..<5).compactMap { index -> String? in
                guard var name = textures["layer\(index)"]?.sprite else { return nil }
                var seen = Set<String>()
                while name.hasPrefix("#") {
                    guard seen.count < 32,seen.insert(name).inserted,let next = textures[String(name.dropFirst())]?.sprite else {
                        throw WorldError.invalid("Invalid item texture reference")
                    }
                    name = next
                }
                let id = ResourceIdentifier(name),key = id.namespace == "minecraft" ? id.path : id.identifier
                guard atlas.tiles[key] != nil else { throw WorldError.invalid("Missing item texture: \(name)") }
                return key
            }
        }
        func models(_ node: [String:Any],depth: Int = 0) -> [String] {
            guard depth < 32 else { return [] }
            let kind = ResourceIdentifier(node["type"] as? String ?? "").identifier
            switch kind {
            case "minecraft:model": return (node["model"] as? String).map { [$0] } ?? []
            case "minecraft:condition": return models(node["on_false"] as? [String:Any] ?? [:],depth: depth+1)
            case "minecraft:range_dispatch","minecraft:select":
                let alternatives = node[kind == "minecraft:select" ? "cases" : "entries"] as? [[String:Any]] ?? []
                let fallback = node["fallback"] as? [String:Any] ?? alternatives.first?["model"] as? [String:Any] ?? [:]
                return models(fallback,depth: depth+1)
            case "minecraft:composite": return (node["models"] as? [[String:Any]] ?? []).prefix(8).flatMap { models($0,depth: depth+1) }
            default: return []
            }
        }
        for (index,path) in paths.enumerated() {
            try progress(LoadingStep(title: "Item models",completed: index,total: paths.count))
            let isModern = path.hasPrefix(modern),root = isModern ? modern : prefix
            let name = String(path.dropFirst(root.count).dropLast(5)),id = "minecraft:"+name
            do {
                let references: [String]
                if isModern {
                    guard let data = try archive.read(path,limit: 2 << 20),let json = try JSONSerialization.jsonObject(with: data) as? [String:Any] else {
                        throw WorldError.invalid("Invalid item definition")
                    }
                    references = models(json["model"] as? [String:Any] ?? [:])
                } else { references = ["minecraft:item/"+name] }
                let resolved = try references.flatMap { try layers($0) }
                if !resolved.isEmpty { result.textures[id] = Array(resolved.prefix(8)) }
            } catch is CancellationError { throw CancellationError() }
            catch { result.issues.append("Item model \(id): \(error.localizedDescription)") }
        }
        try progress(LoadingStep(title: "Item models",completed: paths.count,total: paths.count))
        return result
    }
}
