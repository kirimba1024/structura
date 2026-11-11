import Formats
import Foundation
import WorldModel

enum JigsawProjectCopy {
    static func named(_ original: JigsawProject, name: String, check: () throws -> Void = {}) throws -> JigsawProject {
        var result = try JigsawNames.project(name)
        var namespace = String(result.id.split(separator: ":")[0])
        if namespace == "minecraft" {
            namespace = "minecraft_copy"
            result.id = namespace + ":main"
        }
        func mapped(_ id: String) -> String { namespace + ":" + id.split(separator: ":", maxSplits: 1)[1] }
        let pools = Dictionary(uniqueKeysWithValues: original.pools.map { ($0.id, mapped($0.id)) })
        let templates = Dictionary(uniqueKeysWithValues: original.parts.map { ($0.id, mapped($0.id)) })
        let processors = Dictionary(uniqueKeysWithValues: original.processors.keys.map { ($0, mapped($0)) })
        guard Set(pools.values).count == pools.count, Set(templates.values).count == templates.count, Set(processors.values).count == processors.count else {
            throw WorldError.invalid("The example has resource names that collide across namespaces; the source is unchanged")
        }
        result.generation = original.generation
        result.generation.startPool = pools[original.generation.startPool] ?? original.generation.startPool
        result.processors = Dictionary(uniqueKeysWithValues: original.processors.map { (processors[$0.key]!, $0.value) })
        result.extras = original.extras
        result.extraResources = original.extraResources
        for pool in original.pools {
            try check()
            var copied = pool
            copied.id = pools[pool.id]!
            copied.fallback = pools[pool.fallback] ?? pool.fallback
            for index in copied.elements.indices {
                let element = copied.elements[index]
                copied.elements[index].template = element.template.map { templates[$0] ?? $0 }
                copied.elements[index].processors = processors[element.processors] ?? element.processors
                if let raw = element.opaque { copied.elements[index].opaque = try remap(raw, templates: templates, processors: processors, depth: 0) }
            }
            result.pools.append(copied)
        }
        for part in original.parts {
            try check()
            let decoded = part.template.starts(with: [0x1f, 0x8b]) ? try Inflater.decode(part.template, limit: 128 << 20) : part.template
            var reader = NBTReader(decoded)
            guard case .compound(var fields) = try reader.read(), case .list(let type, let blocks)? = fields["blocks"], type == 10 || blocks.isEmpty else {
                throw WorldError.invalid("The copied part has no typed block list")
            }
            let points = Set(part.connectors.map(\.point))
            fields["blocks"] = .list(
                type: type,
                try blocks.map { block in
                    try check()
                    guard case .compound(var record) = block, let position = record["pos"]?.items, position.count == 3,
                        let x = position[0].integer, let y = position[1].integer, let z = position[2].integer,
                        points.contains(BlockPosition(x: x, y: y, z: z)), case .compound(var nbt)? = record["nbt"],
                        let pool = nbt["pool"]?.text, let replacement = pools[try JigsawID.canonical(pool)]
                    else { return block }
                    nbt["pool"] = .string(replacement)
                    record["nbt"] = .compound(nbt)
                    return .compound(record)
                })
            let template = try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true)
            try result.put(JigsawPart(id: templates[part.id]!, template: template, check: check))
        }
        let verified = try result.verified(check: check)
        if let error = verified.findings().first(where: { $0.severity == "error" }) { throw WorldError.invalid(error.location + ": " + error.message) }
        return verified
    }

    private static func remap(_ entry: JigsawJSON, templates: [String: String], processors: [String: String], depth: Int) throws -> JigsawJSON {
        guard depth < 16, var outer = entry.fields, let raw = outer["element"] else { throw WorldError.invalid("Invalid copied pool element") }
        func mappedElement(_ value: JigsawJSON, depth: Int) throws -> JigsawJSON {
            guard depth < 16, var fields = value.fields else { throw WorldError.invalid("Invalid copied list element") }
            switch fields["element_type"]?.text {
            case "minecraft:single_pool_element", "minecraft:legacy_single_pool_element":
                if let location = fields["location"]?.text, let mapped = templates[try JigsawID.canonical(location)] { fields["location"] = .string(mapped) }
                if let processor = fields["processors"]?.text, let mapped = processors[try JigsawID.canonical(processor)] {
                    fields["processors"] = .string(mapped)
                }
            case "minecraft:list_pool_element":
                if let children = fields["elements"]?.items { fields["elements"] = .array(try children.map { try mappedElement($0, depth: depth + 1) }) }
            default: break
            }
            return .object(fields)
        }
        outer["element"] = try mappedElement(raw, depth: depth)
        return .object(outer)
    }
}
