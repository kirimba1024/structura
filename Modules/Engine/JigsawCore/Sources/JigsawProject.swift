import CryptoKit
import Formats
import Foundation
import WorldModel

package struct JigsawPart: Codable, Equatable, Sendable, Identifiable {
    package let id: String
    package let template: Data
    package let fingerprint: String
    package let dimensions: [Int]
    package let connectors: [JigsawConnector]
    package let jigsawBlocks: Int?
    package let findings: [JigsawFinding]
    package var connectorCount: Int { jigsawBlocks ?? connectors.count }

    package static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.fingerprint == rhs.fingerprint }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: fields.decode(String.self, forKey: .id), template: fields.decode(Data.self, forKey: .template))
    }

    package init(id: String, template: Data, check: () throws -> Void = {}) throws {
        try JigsawProfile.validate()
        self.id = try JigsawID.canonical(id)
        guard template.count <= 8 << 20 else { throw WorldError.invalid("A jigsaw template exceeds 8 MiB") }
        var reader = NBTReader(template.starts(with: [0x1f, 0x8b]) ? try Inflater.decode(template, limit: 128 << 20) : template)
        let loaded = try reader.readStructure()
        guard loaded.root["size"] != nil, loaded.root["Version"] == nil, loaded.root["Regions"] == nil else {
            throw WorldError.invalid("Jigsaw parts require a Java structure template; import a selection to convert other formats")
        }
        let size = loaded.root["size"]?.items.compactMap(\.integer) ?? []
        guard size.count == 3, size.allSatisfy({ (1...128).contains($0) }), (loaded.blocks?.count ?? 0) <= size.reduce(1, *) else {
            throw WorldError.invalid("A jigsaw part must fit within 128 blocks per side")
        }
        let value = try StructureFormat.read(loaded.root, blocks: loaded.blocks)
        guard value.dataVersion == JigsawProfile.dataVersion else {
            throw WorldError.invalid("The initial jigsaw profile requires Minecraft 1.21.1 / DataVersion 3955")
        }
        guard max(value.size.x, value.size.y, value.size.z) <= 128 else { throw WorldError.invalid("A jigsaw part exceeds the 128-block side limit") }
        let positions = Dictionary(uniqueKeysWithValues: value.objects.map { ($0.position, $0.data) })
        var connectors: [JigsawConnector] = []
        var findings: [JigsawFinding] = []
        var external = Set<String>()
        for state in value.palette {
            try check()
            do {
                let id = try JigsawID.canonical(state.name)
                if id.hasPrefix("minecraft:") { _ = try BlockCatalog.resolve(state.identifier) } else { external.insert(String(id.split(separator: ":")[0])) }
            } catch { findings.append(JigsawFinding(error.localizedDescription, at: self.id + " palette", part: self.id)) }
        }
        for namespace in external.sorted() {
            findings.append(
                JigsawFinding("Requires block resources from " + namespace + "; use the matching modded runtime", at: self.id, warning: true, part: self.id))
        }
        var jigsawCount = 0
        let jigsaws = Set(value.palette.indices.filter { value.palette[$0].name == "minecraft:jigsaw" }.map(UInt32.init))
        for (index, state) in value.indices.enumerated() where jigsaws.contains(state) {
            try check()
            jigsawCount += 1
            guard jigsawCount <= 1024 else { throw WorldError.invalid("A part exceeds 1024 jigsaw connectors") }
            let p = BlockPosition(x: index % value.size.x, y: index / (value.size.x * value.size.z), z: index / value.size.x % value.size.z)
            let whereAt = self.id + " [\(p.x),\(p.y),\(p.z)]"
            do {
                let connector = try JigsawConnector(point: p, state: value.palette[Int(state)], data: positions[p])
                connectors.append(connector)
                try connector.validate()
                if positions[p] == nil { throw WorldError.invalid("Jigsaw block has no connector data; apply its fields before export") }
                for key in ["name", "target", "pool", "joint", "final_state"] where positions[p]?[key]?.text == nil {
                    throw WorldError.invalid("Jigsaw connector is missing " + key)
                }
            } catch { findings.append(JigsawFinding(error.localizedDescription, at: whereAt, part: self.id, point: p)) }
        }
        self.template = template
        dimensions = [value.size.x, value.size.y, value.size.z]
        self.connectors = connectors
        jigsawBlocks = jigsawCount
        self.findings = findings
        fingerprint = SHA256.hash(data: template).map { String(format: "%02x", $0) }.joined()
    }

    package init(id: String, clipboard: BlockClipboard, check: () throws -> Void = {}) throws {
        try clipboard.validate()
        let root = try StructureFormat.root(clipboard, spongeVersion: nil)
        try self.init(id: id, template: StructureFormat.encodedRoot(root, extension: "nbt"), check: check)
    }
}

package struct JigsawProject: Codable, Equatable, Sendable {
    package static let templateBudget = 64 << 20
    package var schema = 1
    package var id: String
    package var displayName: String?
    package var names: [String: String]?
    package var description: String
    package var parts: [JigsawPart] = []
    package var pools: [JigsawPool] = []
    package var generation = JigsawGeneration()
    package var processors: [String: JigsawJSON] = [:]
    package var extraResources: [String: Data] = [:]
    package var extras: [String: JigsawJSON] = [:]
    package var packMetadata: [String: JigsawJSON]?
    package var assembly: JigsawAssembly?

    package init(id: String = "my_structures:main", description: String = "Jigsaw structures created with Structura") {
        self.id = id
        self.description = description
    }

    package func name(for id: String) -> String { names?[id] ?? JigsawNames.label(id) }
    package func name(for node: JigsawGraph.Node) -> String {
        node.kind == .part || node.kind == .missingPart ? name(for: node.resource) : JigsawNames.label(node.resource)
    }
    package var title: String { displayName ?? JigsawNames.label(id.hasSuffix(":main") ? String(id.dropLast(5)) : id) }

    package mutating func put(_ part: JigsawPart) throws {
        var updated = parts.filter { $0.id != part.id }
        updated.append(part)
        guard updated.count <= 256, updated.reduce(0, { $0 + $1.template.count }) <= Self.templateBudget,
            updated.reduce(0, { $0 + $1.connectorCount }) <= 10_000
        else { throw WorldError.invalid("The jigsaw project exceeds its 256-part, 10000-connector or 64 MiB template budget") }
        parts = updated.sorted { $0.id < $1.id }
    }

    package func verified(check: () throws -> Void = {}) throws -> Self {
        try JigsawProfile.validate()
        guard schema == 1, parts.count <= 256, pools.count <= 256, pools.reduce(0, { $0 + $1.elements.count }) <= 4096,
            parts.reduce(0, { $0 + $1.template.count }) <= Self.templateBudget, extraResources.count <= 1024,
            extraResources.values.reduce(0, { $0 + $1.count }) <= 16 << 20, processors.count <= 256
        else { throw WorldError.invalid("Invalid or oversized jigsaw project") }
        _ = try JigsawID.canonical(id)
        guard try processors.values.reduce(0, { try $0 + $1.data().count }) <= 16 << 20 else { throw WorldError.invalid("Processor lists exceed 16 MiB") }
        guard Set(parts.map(\.id)).count == parts.count, Set(pools.map(\.id)).count == pools.count else {
            throw WorldError.invalid("Duplicate jigsaw part or pool IDs")
        }
        var result = self
        result.id = try JigsawID.canonical(id)
        result.generation.startPool = try JigsawID.canonical(generation.startPool)
        if !generation.startJigsawName.isEmpty { result.generation.startJigsawName = try JigsawID.canonical(generation.startJigsawName) }
        result.generation.biomeTag = try JigsawID.canonical(generation.biomeTag.hasPrefix("#") ? String(generation.biomeTag.dropFirst()) : generation.biomeTag)
        guard try Set(parts.map { try JigsawID.canonical($0.id) }).count == parts.count else { throw WorldError.invalid("Duplicate canonical part IDs") }
        var processors: [String: JigsawJSON] = [:]
        for (id, value) in self.processors {
            let id = try JigsawID.canonical(id)
            guard processors[id] == nil else { throw WorldError.invalid("Duplicate canonical processor IDs") }
            processors[id] = value
        }
        result.processors = processors
        for index in result.pools.indices {
            result.pools[index].id = try JigsawID.canonical(result.pools[index].id)
            result.pools[index].fallback = try JigsawID.canonical(result.pools[index].fallback)
            for element in result.pools[index].elements.indices {
                result.pools[index].elements[element].template = try result.pools[index].elements[element].template.map { try JigsawID.canonical($0) }
                result.pools[index].elements[element].processors = try JigsawID.canonical(result.pools[index].elements[element].processors)
            }
        }
        guard Set(result.pools.map(\.id)).count == result.pools.count else { throw WorldError.invalid("Duplicate canonical pool IDs") }
        result.parts = []
        for part in parts {
            try check()
            try result.put(part)
        }
        try result.assembly?.verified(in: result)
        return result
    }

    package func findings() -> [JigsawFinding] {
        var result = parts.flatMap(\.findings)
        func problem(_ message: String, _ location: String, warning: Bool = false) { result.append(JigsawFinding(message, at: location, warning: warning)) }
        func validID(_ value: String, _ location: String) -> String? {
            do { return try JigsawID.canonical(value) } catch {
                problem(error.localizedDescription, location)
                return nil
            }
        }
        let partIDs = Set(parts.map(\.id))
        let poolIDs = Set(pools.map(\.id))
        if parts.isEmpty { problem("Add at least one structure part", "Project") }
        _ = validID(id, "Structure ID")
        let g = generation
        if let start = validID(g.startPool, "Start pool"), !poolIDs.contains(start) { problem("Choose a start pool from this project", "Start pool") }
        let startAnchor = g.startJigsawName.isEmpty ? nil : validID(g.startJigsawName, "Start anchor")
        _ = validID(g.biomeTag.hasPrefix("#") ? String(g.biomeTag.dropFirst()) : g.biomeTag, "Biome tag")
        if !(0...20).contains(g.depth) { problem("Depth must be between 0 and 20", "Generation") }
        if !g.maximumDistanceRange.contains(g.maximumDistance) {
            problem("Maximum distance must be between 1 and \(g.maximumDistanceRange.upperBound) for \(g.terrainAdaptation) terrain adaptation", "Generation")
        }
        if let expansion = g.structureExtras["use_expansion_hack"], expansion != .bool(false), expansion != .bool(true) {
            problem("use_expansion_hack must be a boolean", "Generation")
        }
        if !(1...4096).contains(g.spacing) || g.separation < 0 || g.separation >= g.spacing {
            problem("Spacing must exceed separation and be at most 4096", "Placement")
        }
        if !(0...Int(Int32.max)).contains(g.salt) { problem("Salt must be a nonnegative 32-bit integer", "Placement") }
        if !["", "WORLD_SURFACE_WG", "OCEAN_FLOOR_WG", "WORLD_SURFACE", "OCEAN_FLOOR", "MOTION_BLOCKING", "MOTION_BLOCKING_NO_LEAVES"].contains(g.heightmap) {
            problem("Unknown heightmap", "Generation")
        }
        if !["none", "beard_thin", "beard_box", "bury", "encapsulate"].contains(g.terrainAdaptation) { problem("Unknown terrain adaptation", "Generation") }
        if !(-2032...2031).contains(g.startHeight) { problem("Start height is outside the supported range", "Generation") }
        for pool in pools {
            _ = validID(pool.id, pool.id)
            if let fallback = validID(pool.fallback, pool.id), fallback != "minecraft:empty", !poolIDs.contains(fallback) {
                problem("Fallback pool is outside this project: " + fallback, pool.id)
            }
            if pool.elements.isEmpty { problem("The pool has no elements; use an explicit empty element to terminate", pool.id) }
            for element in pool.elements {
                if element.opaque != nil {
                    problem("Imported pool element is preserved but not statically checked", pool.id, warning: true)
                    continue
                }
                if !(1...150).contains(element.weight) { problem("Element weight must be between 1 and 150", pool.id) }
                guard let template = element.template else { continue }
                if let template = validID(template, pool.id), !partIDs.contains(template) { problem("Missing template: " + template, pool.id) }
                if !["rigid", "terrain_matching"].contains(element.projection) { problem("Unknown projection: " + element.projection, pool.id) }
                if element.processorInline == nil, let processor = validID(element.processors, pool.id), processor != "minecraft:empty",
                    processors[processor] == nil
                {
                    problem("External processor requires runtime validation: " + processor, pool.id, warning: true)
                }
            }
        }
        for (id, value) in processors {
            _ = validID(id, "Processors")
            if value.fields?["processors"]?.items == nil { problem("Processor list must contain a processors array", id) }
        }
        if !extraResources.isEmpty {
            problem("Additional imported resources are preserved; their runtime dependencies are not fully checked", "Imported resources", warning: true)
        }
        let partLookup = Dictionary(parts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let poolLookup = Dictionary(pools.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let startAnchor, let start = try? JigsawID.canonical(g.startPool), let pool = poolLookup[start] {
            if let aliases = g.structureExtras["pool_aliases"], aliases != .array([]) {
                problem("Imported pool aliases may redirect the start pool; start anchor requires runtime validation", "Start anchor", warning: true)
            } else {
                if pool.elements.contains(where: { $0.opaque != nil }) {
                    problem("Start anchor cannot be statically checked in an imported pool element", "Start anchor", warning: true)
                }
                if pool.elements.contains(where: { $0.opaque == nil && $0.template == nil }) {
                    problem("An empty start-pool element skips generation before anchor lookup", "Start anchor", warning: true)
                }
                let templates = Set(pool.elements.filter { $0.opaque == nil }.compactMap(\.template).compactMap { try? JigsawID.canonical($0) })
                for template in templates.sorted() {
                    guard let part = partLookup[template] else { continue }
                    if !part.connectors.contains(where: { (try? JigsawID.canonical($0.name)) == startAnchor }) {
                        result.append(
                            JigsawFinding(
                                "Start anchor \(startAnchor) is missing from \(template) in start pool \(start); this element cannot generate",
                                at: "Start anchor", part: template))
                    }
                }
            }
        }
        let targetNames = poolLookup.mapValues { pool in
            Set(pool.elements.compactMap(\.template).compactMap { partLookup[$0] }.flatMap { $0.connectors.map(\.name) })
        }
        for part in parts {
            for c in part.connectors {
                let poolID = try? JigsawID.canonical(c.pool)
                if poolID == "minecraft:empty" { continue }
                guard let poolID, poolLookup[poolID] != nil else {
                    result.append(JigsawFinding("Missing connector pool: " + c.pool, at: part.id, part: part.id, point: c.point))
                    continue
                }
                let names = targetNames[poolID] ?? []
                if !names.contains(c.target) {
                    let message = "No exact connector name matches target " + c.target + "; Minecraft compares saved name and target strings literally."
                    result.append(
                        JigsawFinding(
                            message + " A fallback or empty element may terminate here", at: part.id, warning: true,
                            part: part.id, point: c.point))
                }
            }
        }
        return result
    }

    package func resources(check: () throws -> Void = {}) throws -> [String: Data] {
        try verified(check: check).encodedResources(check: check)
    }

    private func encodedResources(check: () throws -> Void) throws -> [String: Data] {
        guard schema == 1, parts.count <= 256, pools.count <= 256,
            parts.reduce(0, { $0 + $1.template.count }) <= Self.templateBudget
        else { throw WorldError.invalid("Invalid or oversized jigsaw project") }
        for path in extraResources.keys { try JigsawProjectFiles.validateRelativePath(path) }
        let failures = findings().filter { $0.severity == "error" }
        guard failures.isEmpty else { throw WorldError.invalid(failures.prefix(8).map { $0.location + ": " + $0.message }.joined(separator: "\n")) }
        var output = extraResources
        var assemblies = try output.removeValue(forKey: "structura-assembly.json").map(JigsawPackImport.preparedAssemblies) ?? [:]
        if let assembly { assemblies[id] = assembly }
        func add(_ path: String, _ value: Data) throws {
            guard output[path] == nil else { throw WorldError.invalid("Duplicate export path: " + path) }
            output[path] = value
        }
        var metadata = packMetadata ?? [:]
        var pack = metadata["pack"]?.fields ?? [:]
        pack["pack_format"] = .integer(JigsawProfile.packFormat)
        if pack["description"] == nil || pack["description"]?.text != nil { pack["description"] = .string(description) }
        metadata["pack"] = .object(pack)
        try add("pack.mcmeta", JigsawJSON.object(metadata).data())
        if !assemblies.isEmpty {
            let data = try JSONEncoder().encode(assemblies)
            guard data.count <= 16 << 20 else { throw WorldError.invalid("The prepared assemblies exceed 16 MiB") }
            try add("structura-assembly.json", data)
        }
        for part in parts {
            try check()
            let template = try part.template.starts(with: [0x1f, 0x8b]) ? part.template : Deflater.encode(part.template, gzip: true)
            try add(JigsawID.resourcePath(part.id, directory: "structure", extension: "nbt"), template)
        }
        for pool in pools {
            try check()
            var fields = pool.extras
            fields["fallback"] = .string(try JigsawID.canonical(pool.fallback))
            fields["elements"] = .array(
                try pool.elements.map { item in
                    if let opaque = item.opaque { return opaque }
                    var fields = item.extras
                    fields["element_type"] = .string(
                        item.template == nil
                            ? "minecraft:empty_pool_element" : item.legacy ? "minecraft:legacy_single_pool_element" : "minecraft:single_pool_element")
                    if let template = item.template {
                        fields["location"] = .string(try JigsawID.canonical(template))
                        fields["projection"] = .string(item.projection)
                        fields["processors"] = try item.processorInline ?? .string(JigsawID.canonical(item.processors))
                    }
                    var entry = item.entryExtras ?? [:]
                    entry["weight"] = .integer(item.weight)
                    entry["element"] = .object(fields)
                    return .object(entry)
                })
            try add(JigsawID.resourcePath(pool.id, directory: "worldgen/template_pool", extension: "json"), JigsawJSON.object(fields).data())
        }
        let g = generation
        var structure = g.structureExtras
        structure["type"] = .string("minecraft:jigsaw")
        structure["biomes"] = .string("#" + g.biomeTag.trimmingCharacters(in: CharacterSet(charactersIn: "#")))
        structure["start_pool"] = .string(try JigsawID.canonical(g.startPool))
        structure["size"] = .integer(g.depth)
        structure["max_distance_from_center"] = .integer(g.maximumDistance)
        var height = g.startHeightExtras ?? [:]
        height["absolute"] = .integer(g.startHeight)
        structure["start_height"] = .object(height)
        structure["terrain_adaptation"] = .string(g.terrainAdaptation)
        if structure["use_expansion_hack"] == nil { structure["use_expansion_hack"] = .bool(false) }
        if structure["step"] == nil { structure["step"] = .string("surface_structures") }
        if structure["spawn_overrides"] == nil { structure["spawn_overrides"] = .object([:]) }
        if !g.heightmap.isEmpty {
            structure["project_start_to_heightmap"] = .string(g.heightmap)
        } else {
            structure.removeValue(forKey: "project_start_to_heightmap")
        }
        if !g.startJigsawName.isEmpty {
            structure["start_jigsaw_name"] = .string(try JigsawID.canonical(g.startJigsawName))
        } else {
            structure.removeValue(forKey: "start_jigsaw_name")
        }
        try add(JigsawID.resourcePath(id, directory: "worldgen/structure", extension: "json"), JigsawJSON.object(structure).data())
        var placement = g.placementExtras
        placement["type"] = .string("minecraft:random_spread")
        placement["spacing"] = .integer(g.spacing)
        placement["separation"] = .integer(g.separation)
        placement["salt"] = .integer(g.salt)
        var set = g.structureSetExtras ?? [:]
        if set["structures"] == nil { set["structures"] = .array([.object(["structure": .string(try JigsawID.canonical(id)), "weight": .integer(1)])]) }
        set["placement"] = .object(placement)
        if g.naturalPlacement != false {
            try add(JigsawID.resourcePath(id, directory: "worldgen/structure_set", extension: "json"), JigsawJSON.object(set).data())
        }
        for (id, json) in processors { try add(JigsawID.resourcePath(id, directory: "worldgen/processor_list", extension: "json"), json.data()) }
        return output
    }
}
