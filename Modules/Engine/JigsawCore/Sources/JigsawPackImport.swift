import FileIO
import Foundation
import WorldModel

package enum JigsawPackImport {
    package static func structure(_ file: URL, check: () throws -> Void = {}) throws -> JigsawProject {
        let parts = file.standardizedFileURL.pathComponents
        guard
            let index = parts.indices.first(where: { i in i + 4 < parts.count && parts[i] == "data" && parts[i + 2] == "worldgen" && parts[i + 3] == "structure"
            }),
            file.pathExtension == "json"
        else { throw WorldError.invalid("Choose data/<namespace>/worldgen/structure/<name>.json inside an unpacked datapack") }
        var root = file.standardizedFileURL
        for _ in index..<parts.count { root.deleteLastPathComponent() }
        let name = parts[(index + 4)...].joined(separator: "/").dropLast(5)
        return try pack(root, structure: parts[index + 1] + ":" + name, check: check)
    }

    package static func pack(_ directory: URL, structure id: String, check: () throws -> Void = {}) throws -> JigsawProject {
        try pack(resources: resources(directory, check: check), structure: id, check: check)
    }

    package static func pack(resources: [String: Data], structure id: String, check: () throws -> Void = {}) throws -> JigsawProject {
        let id = try JigsawID.canonical(id)
        var files = resources
        func json(_ path: String) throws -> [String: JigsawJSON] {
            guard let data = files[path], data.count <= 1 << 20, let fields = try JSONDecoder().decode(JigsawJSON.self, from: data).fields else {
                throw WorldError.invalid("Missing, oversized or invalid JSON object: " + path)
            }
            return fields
        }
        let metadata = try json("pack.mcmeta")
        guard metadata["pack"]?.fields?["pack_format"]?.integer == JigsawProfile.packFormat else {
            throw WorldError.invalid("Import requires the Minecraft 1.21.1 datapack format 48; other profiles are not converted")
        }
        let structurePath = try JigsawID.resourcePath(id, directory: "worldgen/structure", extension: "json")
        var definition = try json(structurePath)
        guard definition["type"]?.text == "minecraft:jigsaw", let start = definition["start_pool"]?.text,
            let depth = definition["size"]?.integer, let distance = definition["max_distance_from_center"]?.integer,
            let height = definition["start_height"]?.fields?["absolute"]?.integer,
            let biome = definition["biomes"]?.text, biome.hasPrefix("#")
        else {
            throw WorldError.invalid(
                "This editor profile imports jigsaw structures with an absolute start height and a biome tag. Other height providers and biome selectors stay in the source pack."
            )
        }
        var project = JigsawProject(id: id, description: metadata["pack"]?.fields?["description"]?.text ?? "Imported jigsaw pack")
        project.packMetadata = metadata
        project.generation.startPool = start
        project.generation.depth = depth
        project.generation.maximumDistance = distance
        project.generation.startHeight = height
        var heightFields = definition["start_height"]?.fields ?? [:]
        heightFields.removeValue(forKey: "absolute")
        project.generation.startHeightExtras = heightFields.isEmpty ? nil : heightFields
        project.generation.biomeTag = String(biome.dropFirst())
        project.generation.heightmap = definition["project_start_to_heightmap"]?.text ?? ""
        project.generation.terrainAdaptation = definition["terrain_adaptation"]?.text ?? "none"
        project.generation.startJigsawName = definition["start_jigsaw_name"]?.text ?? ""
        for key in [
            "type", "start_pool", "size", "max_distance_from_center", "start_height", "biomes", "project_start_to_heightmap", "terrain_adaptation",
            "start_jigsaw_name",
        ] { definition.removeValue(forKey: key) }
        project.generation.structureExtras = definition
        files.removeValue(forKey: "pack.mcmeta")
        files.removeValue(forKey: structurePath)
        let setCandidates = try files.keys.filter { resourceID($0, directory: "worldgen/structure_set", suffix: ".json") != nil }.sorted().filter { path in
            try json(path)["structures"]?.items?.contains { $0.fields?["structure"]?.text == id } == true
        }
        guard setCandidates.count <= 1 else {
            throw WorldError.invalid("This structure belongs to multiple structure sets; select one placement before importing")
        }
        project.generation.naturalPlacement = !setCandidates.isEmpty
        if let setPath = setCandidates.first {
            guard resourceID(setPath, directory: "worldgen/structure_set", suffix: ".json") == id else {
                throw WorldError.invalid("This editor profile requires the structure set to use the structure ID; its original files are unchanged")
            }
            var set = try json(setPath)
            guard var placement = set["placement"]?.fields, placement["type"]?.text == "minecraft:random_spread",
                let spacing = placement["spacing"]?.integer, let separation = placement["separation"]?.integer, let salt = placement["salt"]?.integer
            else { throw WorldError.invalid("This editor profile imports random_spread structure placement") }
            project.generation.spacing = spacing
            project.generation.separation = separation
            project.generation.salt = salt
            for key in ["type", "spacing", "separation", "salt"] { placement.removeValue(forKey: key) }
            project.generation.placementExtras = placement
            set.removeValue(forKey: "placement")
            project.generation.structureSetExtras = set
            files.removeValue(forKey: setPath)
        }
        for path in files.keys.sorted() {
            try check()
            if let id = resourceID(path, directory: "structure", suffix: ".nbt"), let data = files[path] {
                try project.put(JigsawPart(id: id, template: data, check: check))
                files.removeValue(forKey: path)
            } else if let id = resourceID(path, directory: "worldgen/template_pool", suffix: ".json") {
                var fields = try json(path)
                guard let fallback = fields["fallback"]?.text, let entries = fields["elements"]?.items else {
                    throw WorldError.invalid("Invalid template pool: " + id)
                }
                var pool = JigsawPool(id: id, fallback: fallback)
                for entry in entries {
                    guard var outer = entry.fields, var element = outer["element"]?.fields,
                        let weight = outer["weight"]?.integer, let type = element["element_type"]?.text
                    else { throw WorldError.invalid("Invalid pool element in " + id) }
                    var item = JigsawPoolElement(
                        template: element["location"]?.text, weight: weight,
                        projection: element["projection"]?.text ?? "rigid", processors: element["processors"]?.text ?? "minecraft:empty",
                        legacy: type == "minecraft:legacy_single_pool_element")
                    if !["minecraft:single_pool_element", "minecraft:legacy_single_pool_element", "minecraft:empty_pool_element"].contains(type) {
                        item.opaque = entry
                    } else {
                        if type != "minecraft:empty_pool_element" && item.template == nil {
                            throw WorldError.invalid("A single pool element has no template in " + id)
                        }
                        if type == "minecraft:empty_pool_element" { item.template = nil }
                        if case .object? = element["processors"] { item.processorInline = element["processors"] }
                        if let processors = element["processors"], processors.text == nil && processors.fields == nil {
                            throw WorldError.invalid("Unsupported processor reference in " + id)
                        }
                        for key in ["element_type", "location", "projection", "processors"] { element.removeValue(forKey: key) }
                        outer.removeValue(forKey: "weight")
                        outer.removeValue(forKey: "element")
                        item.entryExtras = outer.isEmpty ? nil : outer
                        item.extras = element
                    }
                    pool.elements.append(item)
                }
                fields.removeValue(forKey: "fallback")
                fields.removeValue(forKey: "elements")
                pool.extras = fields
                project.pools.append(pool)
                files.removeValue(forKey: path)
            } else if let id = resourceID(path, directory: "worldgen/processor_list", suffix: ".json") {
                project.processors[id] = .object(try json(path))
                files.removeValue(forKey: path)
            }
        }
        files.removeValue(forKey: "structura-export.json")
        project.extraResources = files
        return try project.verified(check: check)
    }

    private static func resourceID(_ path: String, directory: String, suffix: String) -> String? {
        let parts = path.split(separator: "/", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[0] == "data", parts[2].hasPrefix(directory + "/"), parts[2].hasSuffix(suffix) else { return nil }
        return try? JigsawID.canonical(parts[1] + ":" + parts[2].dropFirst(directory.count + 1).dropLast(suffix.count))
    }

    private static func resources(_ directory: URL, check: () throws -> Void) throws -> [String: Data] {
        let directory = directory.standardizedFileURL.resolvingSymlinksInPath()
        var failure: Error?
        guard
            let enumerator = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey], options: [],
                errorHandler: { _, error in
                    failure = error
                    return false
                })
        else { throw WorldError.invalid("Cannot read the datapack directory") }
        var result: [String: Data] = [:]
        var count = 0
        var bytes = 0
        for case let file as URL in enumerator {
            try check()
            count += 1
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            guard count <= 4096, values.isSymbolicLink != true, values.isDirectory == true || values.isRegularFile == true else {
                throw WorldError.invalid("The datapack contains symbolic links, special files or too many entries")
            }
            if values.isRegularFile == true {
                let prefix = directory.path + "/"
                let resolved = file.resolvingSymlinksInPath().path
                guard resolved.hasPrefix(prefix) else { throw WorldError.invalid("A datapack entry escaped its source directory") }
                let path = String(resolved.dropFirst(prefix.count))
                try JigsawProjectFiles.validateRelativePath(path)
                if !path.contains("/"), path.hasSuffix(".structurajigsaw") { continue }
                let data = try BoundedFile.read(file, limit: 8 << 20, reason: "A datapack resource exceeds 8 MiB")
                bytes += data.count
                guard result.count < 2048, bytes <= 80 << 20 else { throw WorldError.invalid("Datapack import exceeds 2048 files or 80 MiB") }
                result[path] = data
            }
        }
        if let failure { throw failure }
        return result
    }
}
