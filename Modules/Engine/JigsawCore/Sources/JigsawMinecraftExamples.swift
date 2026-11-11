import CryptoKit
import Formats
import Foundation
import WorldModel

package struct JigsawMinecraftExample: Sendable, Equatable, Identifiable {
    package let id: String
    package let title: String
    package let unavailableReason: String?
}

package enum JigsawMinecraftExamples {
    package static func catalog(_ client: URL, check: () throws -> Void = {}) throws -> [JigsawMinecraftExample] {
        try catalog(ZipArchive(url: client), check: check)
    }

    package static func catalog(_ archive: ZipArchive, check: () throws -> Void = {}) throws -> [JigsawMinecraftExample] {
        try validate(archive)
        let prefix = "data/minecraft/worldgen/structure/"
        let names = [
            "ancient_city": "Ancient city", "bastion_remnant": "Bastion", "pillager_outpost": "Pillager outpost",
            "trail_ruins": "Trail ruins", "trial_chambers": "Trial chambers", "village_desert": "Desert village",
            "village_plains": "Plains village", "village_savanna": "Savanna village", "village_snowy": "Snowy village", "village_taiga": "Taiga village",
        ]
        var result: [JigsawMinecraftExample] = []
        let paths = archive.entries.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }.sorted()
        guard paths.count <= 128 else { throw WorldError.invalid("The Minecraft example list exceeds 128 entries") }
        for path in paths {
            try check()
            let fields = try json(archive, path)
            guard fields["type"]?.text == "minecraft:jigsaw" else { continue }
            let name = String(path.dropFirst(prefix.count).dropLast(5))
            result.append(.init(id: try JigsawID.canonical(name), title: names[name] ?? JigsawNames.label(name), unavailableReason: reason(fields)))
        }
        return result.sorted { $0.title == $1.title ? $0.id < $1.id : $0.title < $1.title }
    }

    package static func project(_ id: String, client: URL, name: String, check: () throws -> Void = {}) throws -> JigsawProject {
        try project(id, archive: ZipArchive(url: client), name: name, check: check)
    }

    package static func project(_ id: String, archive: ZipArchive, name: String, check: () throws -> Void = {}) throws -> JigsawProject {
        let name = try JigsawNames.checked(name)
        try validate(archive)
        try check()
        let id = try JigsawID.canonical(id)
        guard id.hasPrefix("minecraft:") else { throw WorldError.invalid("Choose a Minecraft example from this client") }
        let path = try JigsawID.resourcePath(id, directory: "worldgen/structure", extension: "json")
        let definition = try json(archive, path)
        if let reason = reason(definition) { throw WorldError.invalid(reason) }
        guard let start = definition["start_pool"]?.text, let biome = definition["biomes"]?.text else {
            throw WorldError.invalid("This Minecraft example has no start pool or biome tag")
        }
        let biomePath = try JigsawID.resourcePath(String(biome.dropFirst()), directory: "tags/worldgen/biome", extension: "json")
        _ = try json(archive, biomePath)
        var closure = MinecraftJigsawClosure(archive: archive)
        try closure.load(start, check: check)
        closure.files[path] = try JigsawJSON.object(definition).data()
        closure.files["pack.mcmeta"] = try JigsawJSON.object([
            "pack": .object(["pack_format": .integer(JigsawProfile.packFormat), "description": .string("Minecraft example")])
        ]).data()
        var project = try JigsawPackImport.pack(resources: closure.files, structure: id, check: check)
        let setPaths = archive.entries.keys.filter { $0.hasPrefix("data/minecraft/worldgen/structure_set/") && $0.hasSuffix(".json") }.sorted()
        guard setPaths.count <= 256 else { throw WorldError.invalid("The client contains more than 256 structure sets") }
        let sets = try setPaths.compactMap { path -> JigsawJSON? in
            try check()
            let fields = try json(archive, path)
            return fields["structures"]?.items?.contains { $0.fields?["structure"]?.text == id } == true ? .object(fields) : nil
        }
        guard sets.count <= 1 else { throw WorldError.invalid("This example has more than one placement; its original settings are kept in the client") }
        if let source = sets.first, let fields = source.fields {
            guard var placement = fields["placement"]?.fields, placement["type"]?.text == "minecraft:random_spread",
                let spacing = placement["spacing"]?.integer, let separation = placement["separation"]?.integer, let salt = placement["salt"]?.integer
            else {
                throw WorldError.invalid("This example needs a placement type that the editor cannot copy yet")
            }
            project.generation.spacing = spacing
            project.generation.separation = separation
            project.generation.salt = salt
            for key in ["type", "spacing", "separation", "salt"] { placement.removeValue(forKey: key) }
            project.generation.placementExtras = placement
            project.generation.structureSetExtras = fields.filter { !["placement", "structures"].contains($0.key) }
            project.extras["minecraft_source_structure_set"] = source
        }
        project.generation.naturalPlacement = false
        project.extras["minecraft_source"] = .object([
            "version": .string(JigsawProfile.minecraft), "structure": .string(id),
            "client_sha256": .string(SHA256.hash(data: archive.data).map { String(format: "%02x", $0) }.joined()),
            "external_features": .array(closure.features.sorted().map(JigsawJSON.string)), "biome_tag": .string(String(biome.dropFirst())),
        ])
        var copied = try JigsawProjectCopy.named(project, name: name, check: check)
        if let first = closure.startingTemplate {
            copied.extras["minecraft_start_part"] = .string(String(copied.id.split(separator: ":")[0]) + ":" + first.split(separator: ":")[1])
        }
        return copied
    }

    private static func validate(_ archive: ZipArchive) throws {
        try JigsawProfile.validate()
        let fields = try json(archive, "version.json")
        guard fields["id"]?.text == JigsawProfile.minecraft, fields["world_version"]?.integer == JigsawProfile.dataVersion,
            fields["pack_version"]?.fields?["data"]?.integer == JigsawProfile.packFormat
        else {
            throw WorldError.invalid("Minecraft examples currently need the Java 1.21.1 client. Choose its client JAR in Resources.")
        }
    }

    private static func reason(_ fields: [String: JigsawJSON]) -> String? {
        guard fields["type"]?.text == "minecraft:jigsaw", fields["start_pool"]?.text != nil,
            fields["size"]?.integer != nil, fields["max_distance_from_center"]?.integer != nil
        else {
            return "Unsupported jigsaw settings in this client."
        }
        guard let height = fields["start_height"]?.fields, height["absolute"]?.integer != nil,
            height["type"] == nil, height["above_bottom"] == nil, height["below_top"] == nil
        else {
            return "Uses a variable start height. This editor cannot copy it yet."
        }
        guard fields["biomes"]?.text?.hasPrefix("#") == true else { return "Uses a biome selector this editor cannot copy yet." }
        if let aliases = fields["pool_aliases"], aliases != .array([]) { return "Uses dynamic pool aliases. This editor cannot copy them yet." }
        return nil
    }

    fileprivate static func json(_ archive: ZipArchive, _ path: String) throws -> [String: JigsawJSON] {
        guard let data = try archive.read(path, limit: 1 << 20), let fields = try JSONDecoder().decode(JigsawJSON.self, from: data).fields else {
            throw WorldError.invalid("The Minecraft example is missing a valid JSON resource: " + path)
        }
        return fields
    }
}

private struct MinecraftJigsawClosure {
    let archive: ZipArchive
    var files: [String: Data] = [:]
    var features = Set<String>()
    var startingTemplate: String?
    private var pools = Set<String>()
    private var templates = Set<String>()
    private var processors = Set<String>()
    private var bytes = 0
    private var jsonBytes = 0
    private var elements = 0

    init(archive: ZipArchive) { self.archive = archive }

    mutating func load(_ start: String, check: () throws -> Void) throws {
        let start = try JigsawID.canonical(start)
        var pending = [start]
        while let id = pending.popLast() {
            try check()
            if id == "minecraft:empty" || pools.contains(id) { continue }
            guard pools.count < 256 else { throw WorldError.invalid("This example exceeds 256 pools") }
            pools.insert(id)
            let path = try JigsawID.resourcePath(id, directory: "worldgen/template_pool", extension: "json")
            let fields = try JigsawMinecraftExamples.json(archive, path)
            guard let fallback = fields["fallback"]?.text, let elements = fields["elements"]?.items else {
                throw WorldError.invalid("Invalid example pool: " + id)
            }
            pending.append(try JigsawID.canonical(fallback))
            try store(fields, at: path)
            for entry in elements {
                try check()
                guard let fields = entry.fields, let weight = fields["weight"]?.integer, (1...150).contains(weight), let element = fields["element"] else {
                    throw WorldError.invalid("Invalid weighted element in " + id)
                }
                try visit(element, pending: &pending, depth: 0, starting: id == start, check: check)
            }
        }
    }

    private mutating func visit(_ element: JigsawJSON, pending: inout [String], depth: Int, starting: Bool, check: () throws -> Void) throws {
        try check()
        elements += 1
        guard elements <= 4096 else { throw WorldError.invalid("This example exceeds 4096 pool elements") }
        guard depth < 16, let fields = element.fields, let type = fields["element_type"]?.text else {
            throw WorldError.invalid("Invalid nested example element")
        }
        switch type {
        case "minecraft:empty_pool_element": return
        case "minecraft:list_pool_element":
            guard let children = fields["elements"]?.items else { throw WorldError.invalid("An example list element has no children") }
            for child in children { try visit(child, pending: &pending, depth: depth + 1, starting: starting, check: check) }
        case "minecraft:feature_pool_element":
            guard let feature = fields["feature"]?.text else { throw WorldError.invalid("An example uses an unsupported inline feature") }
            let id = try JigsawID.canonical(feature)
            _ = try JigsawMinecraftExamples.json(archive, JigsawID.resourcePath(id, directory: "worldgen/placed_feature", extension: "json"))
            features.insert(id)
        case "minecraft:single_pool_element", "minecraft:legacy_single_pool_element":
            guard let template = fields["location"]?.text else { throw WorldError.invalid("An example element has no template") }
            if let processor = fields["processors"]?.text {
                let id = try JigsawID.canonical(processor)
                if id != "minecraft:empty", processors.insert(id).inserted {
                    guard processors.count <= 256 else { throw WorldError.invalid("This example exceeds 256 processor lists") }
                    let path = try JigsawID.resourcePath(id, directory: "worldgen/processor_list", extension: "json")
                    let fields = try JigsawMinecraftExamples.json(archive, path)
                    guard fields["processors"]?.items != nil else { throw WorldError.invalid("Invalid example processor list: " + id) }
                    try store(fields, at: path)
                }
            } else if fields["processors"]?.fields?["processors"]?.items == nil {
                throw WorldError.invalid("An example has an unsupported processor reference")
            }
            let id = try JigsawID.canonical(template)
            if starting, startingTemplate == nil { startingTemplate = id }
            if templates.insert(id).inserted {
                guard templates.count <= 256 else { throw WorldError.invalid("This example exceeds 256 structure parts") }
                let path = try JigsawID.resourcePath(id, directory: "structure", extension: "nbt")
                guard let data = try archive.read(path, limit: 8 << 20) else {
                    throw WorldError.invalid(
                        "This example is missing a building in your client: " + JigsawNames.label(id) + ". Choose another example; the current project is kept."
                    )
                }
                bytes += data.count
                guard bytes <= JigsawProject.templateBudget else { throw WorldError.invalid("This example exceeds the 64 MiB template budget") }
                let part = try JigsawPart(id: id, template: data, check: check)
                if let error = part.findings.first(where: { $0.severity == "error" }) {
                    throw WorldError.invalid(
                        "This example has invalid connector settings in " + JigsawNames.label(id) + ": " + error.message + ". The current project is kept.")
                }
                files[path] = data
                for connector in part.connectors { pending.append(try JigsawID.canonical(connector.pool)) }
            }
        default: throw WorldError.invalid("This example uses an unsupported pool element: " + type)
        }
    }

    private mutating func store(_ fields: [String: JigsawJSON], at path: String) throws {
        let data = try JigsawJSON.object(fields).data()
        jsonBytes += data.count
        guard jsonBytes <= 16 << 20 else { throw WorldError.invalid("The example pool and processor metadata exceeds 16 MiB") }
        files[path] = data
    }
}
