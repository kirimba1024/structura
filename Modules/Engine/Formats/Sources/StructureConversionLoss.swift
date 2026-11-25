import Foundation
import WorldModel

package enum StructureConversionLoss {
    package static func textWarnings(_ root: NBT) -> [String] {
        func losesType(_ node: NBT) -> Bool {
            switch node {
            case .list(let type, let values):
                return values.isEmpty ? type != 0 : values.contains(where: losesType)
            case .compound(let fields): return fields.values.contains(where: losesType)
            default: return false
            }
        }
        return losesType(root) ? ["SNBT does not retain the element types of empty NBT lists"] : []
    }

    private indirect enum Schema: Sendable {
        case retained
        case fields(String, [String: Schema])
        case list(Schema)
        case values(Schema)
    }

    private static let palette = Schema.fields("Palette entry fields are omitted", ["Name": .retained, "Properties": .retained])
    private static let block = Schema.fields("Block record fields are omitted", ["pos": .retained, "state": .retained, "nbt": .retained])
    private static let entity = Schema.fields("Additional entity record fields are omitted", ["pos": .retained, "blockPos": .retained, "nbt": .retained])
    private static let vector = Schema.fields("Vector fields are omitted", ["x": .retained, "y": .retained, "z": .retained])

    package static func warnings(_ root: NBT, container: StructureContainer, blocks: StructureBlocks?, paletteIndex: Int = 0) -> [String] {
        var result: [String] = []
        let schema: Schema
        if container == .alpha {
            result.append("Legacy numeric blocks are normalized to Java 1.21; legacy metadata and origin are omitted")
            schema = fields(
                "Document fields are omitted", ["Materials", "Width", "Height", "Length", "Blocks", "Data", "AddBlocks", "TileEntities", "Entities"])
        } else if container == .litematic {
            result.append("Litematic region layout, signed origin, ticks and metadata are normalized")
            let region = fields(
                "Litematic region fields are omitted", ["BlockStates", "TileEntities", "Entities", "PendingBlockTicks", "PendingFluidTicks"],
                children: [
                    "Position": vector, "Size": vector, "BlockStatePalette": .list(palette),
                ])
            schema = fields(
                "Document fields are omitted", ["Version", "SubVersion", "MinecraftDataVersion", "Metadata"], children: ["Regions": .values(region)])
        } else {
            let sponge = container.content(root)
            if container.isSponge {
                if sponge["Offset"] != nil { result.append("Sponge offset is normalized to zero") }
                if ["Metadata", "Biomes", "BiomeData"].contains(where: { sponge[$0] != nil }) {
                    result.append("Sponge metadata and biomes are not carried by the destination")
                }
                let record = fields("Additional entity record fields are omitted", ["Id", "Pos", "Data"])
                let modern = sponge["Version"]?.integer == 3
                let payload = fields("Sponge block container fields are omitted", ["Palette", "Data"], children: ["BlockEntities": .list(record)])
                var children: [String: Schema] = ["Entities": modern ? .list(record) : .retained]
                if modern {
                    children["Blocks"] = payload
                } else {
                    for key in ["Palette", "PaletteMax", "BlockData", sponge["Version"]?.integer == 1 ? "TileEntities" : "BlockEntities"] {
                        children[key] = .retained
                    }
                }
                let content = fields(
                    "Sponge fields are omitted", ["Version", "DataVersion", "Width", "Height", "Length", "Offset", "Metadata", "Biomes", "BiomeData"],
                    children: children)
                schema = container == .wrappedSponge ? fields("Document fields are omitted", [], children: ["Schematic": content]) : content
            } else {
                if root["palettes"] != nil { result.append("Only alternate palette \(paletteIndex) is exported") }
                schema = fields(
                    "Document fields are omitted", ["DataVersion", "size"],
                    children: [
                        "palette": .list(palette), "palettes": .list(.list(palette)), "blocks": .list(block), "entities": .list(entity),
                    ])
            }
        }
        var omitted: [String: Set<String>] = [:]
        var content = root
        if case .compound(var fields) = content {
            fields[StructureReferenceScope.key] = nil
            content = .compound(fields)
        }
        inspect(content, using: schema, path: "", omitted: &omitted)
        if let blocks {
            for extra in blocks.extras.values { inspect(.compound(extra), using: block, path: "blocks[]", omitted: &omitted) }
        }
        return result + omitted.keys.sorted().map { $0 + ": " + omitted[$0]!.sorted().joined(separator: ", ") }
    }

    private static func fields(_ label: String, _ names: [String], children: [String: Schema] = [:]) -> Schema {
        .fields(label, Dictionary(names.map { ($0, Schema.retained) }, uniquingKeysWith: { first, _ in first }).merging(children) { _, child in child })
    }

    private static func inspect(_ node: NBT, using schema: Schema, path: String, omitted: inout [String: Set<String>]) {
        switch schema {
        case .retained: break
        case .fields(let label, let children):
            guard case .compound(let fields) = node else { return }
            for (key, value) in fields {
                let location = path.isEmpty ? key : path + "." + key
                if let child = children[key] {
                    inspect(value, using: child, path: location, omitted: &omitted)
                } else {
                    omitted[label, default: []].insert(location)
                }
            }
        case .list(let child):
            for value in node.items { inspect(value, using: child, path: path + "[]", omitted: &omitted) }
        case .values(let child):
            guard case .compound(let fields) = node else { return }
            for (key, value) in fields { inspect(value, using: child, path: path + "." + key, omitted: &omitted) }
        }
    }
}
