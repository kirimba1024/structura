import Foundation
import WorldModel

package enum JavaHorizontalConnections {
    private struct Rule: Decodable, Sendable {
        let mask: Int
        let variants: [String: Int]
    }
    private struct Profile: Decodable, Sendable {
        let blocks: [String: Rule]
        let wooden: Set<String>
        let panes: Set<String>
    }
    private static let profiles: Result<[Int: Profile], Error> = Result {
        guard let file = Bundle.module.url(forResource: "JavaHorizontalConnections.json", withExtension: "gz") else {
            throw WorldError.invalid("Verified block connection data are missing")
        }
        let decoded = try JSONDecoder().decode([String: Profile].self, from: Inflater.decode(Data(contentsOf: file)))
        guard !decoded.isEmpty else { throw WorldError.invalid("Verified block connection data are empty") }
        var result: [Int: Profile] = [:]
        for (key, profile) in decoded {
            guard let version = Int(key), !profile.blocks.isEmpty,
                !profile.wooden.isEmpty, !profile.panes.isEmpty,
                profile.wooden.union(profile.panes).allSatisfy({ profile.blocks[$0] != nil }),
                profile.blocks.values.allSatisfy({ (0...0xFFFFFF).contains($0.mask) && $0.variants.values.allSatisfy { (0...0xFFFFFF).contains($0) } })
            else { throw WorldError.invalid("Verified block connection data are invalid") }
            result[version] = profile
        }
        return result
    }

    package static func isConnectable(_ state: BlockState) throws -> Bool {
        if state.name == "minecraft:nether_brick_fence" { return true }
        guard state.name == "minecraft:iron_bars" || state.name.hasSuffix("_fence") || state.name.hasSuffix("_pane") else { return false }
        return try profiles.get().values.contains { $0.wooden.contains(state.name) || $0.panes.contains(state.name) }
    }

    package static func connects(_ block: BlockState, to neighbour: BlockState, direction: BlockDirection, dataVersion: Int) throws -> Bool {
        guard let profile = try profiles.get()[dataVersion] else {
            throw WorldError.invalid("Automatic block connections are not verified for DataVersion \(dataVersion). Use Exact state instead")
        }
        let group: Int
        if profile.wooden.contains(block.name) {
            group = 0
        } else if block.name == "minecraft:nether_brick_fence" {
            group = 4
        } else if profile.panes.contains(block.name) {
            group = 8
        } else {
            throw WorldError.invalid("Automatic connections do not support \(block.name)")
        }
        guard let side = direction.quarterTurnsFromNorth else { throw WorldError.invalid("Block connections need a horizontal direction") }
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        if let reason = schema.restriction(block) { throw WorldError.invalid(reason) }
        guard let rule = profile.blocks[neighbour.name],
            let definition = schema.definitions?[neighbour.name]
        else { throw WorldError.invalid("Automatic block connections cannot determine the shape of \(neighbour.name)") }
        for (key, value) in neighbour.properties where definition.properties[key]?.contains(value) != true {
            throw WorldError.invalid("Automatic block connections cannot interpret \(neighbour.name)[\(key)=\(value)]")
        }
        let properties = definition.defaults.merging(neighbour.properties, uniquingKeysWith: { _, explicit in explicit })
        let key = properties.keys.sorted().map { $0 + "=" + properties[$0]! }.joined(separator: ",")
        let mask = rule.variants[key] ?? rule.mask
        let bit = side + group
        guard mask & (1 << (bit + 12)) == 0 else {
            throw WorldError.invalid(
                "The shape of \(neighbour.name) depends on saved block data. Automatic block connections do not support it yet; use Exact state")
        }
        return mask & (1 << bit) != 0
    }
}
