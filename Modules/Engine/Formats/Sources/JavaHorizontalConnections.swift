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
        let walls: Set<String>
        let stairs: Set<String>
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
                !profile.wooden.isEmpty, !profile.panes.isEmpty, !profile.walls.isEmpty, !profile.stairs.isEmpty,
                profile.wooden.union(profile.panes).union(profile.walls).union(profile.stairs).allSatisfy({ profile.blocks[$0] != nil }),
                profile.blocks.values.allSatisfy({
                    (0...0x7F_FFFF_FFFF).contains($0.mask) && $0.variants.values.allSatisfy { (0...0x7F_FFFF_FFFF).contains($0) }
                })
            else { throw WorldError.invalid("Verified block connection data are invalid") }
            result[version] = profile
        }
        return result
    }

    package static func isConnectable(_ state: BlockState) throws -> Bool {
        if state.name == "minecraft:nether_brick_fence" { return true }
        guard state.name == "minecraft:iron_bars" || state.name.hasSuffix("_fence") || state.name.hasSuffix("_pane") || state.name.hasSuffix("_wall") else {
            return false
        }
        return try profiles.get().values.contains { $0.wooden.contains(state.name) || $0.panes.contains(state.name) || $0.walls.contains(state.name) }
    }

    package static func isWall(_ state: BlockState) throws -> Bool {
        guard state.name.hasSuffix("_wall") else { return false }
        return try profiles.get().values.contains { $0.walls.contains(state.name) }
    }

    package static func isStair(_ state: BlockState) throws -> Bool {
        guard state.name.hasSuffix("_stairs") else { return false }
        return try profiles.get().values.contains { $0.stairs.contains(state.name) }
    }

    package static func stairKinds(dataVersion: Int) throws -> Set<String> {
        guard let profile = try profiles.get()[dataVersion] else {
            throw WorldError.invalid("Automatic stair shapes are not verified for DataVersion \(dataVersion). Use an explicit shape instead")
        }
        return profile.stairs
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
        } else if profile.walls.contains(block.name) {
            group = 24
        } else {
            throw WorldError.invalid("Automatic connections do not support \(block.name)")
        }
        guard let side = direction.quarterTurnsFromNorth else { throw WorldError.invalid("Block connections need a horizontal direction") }
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        if let reason = schema.restriction(block) { throw WorldError.invalid(reason) }
        let mask = try mask(neighbour, profile: profile, dataVersion: dataVersion)
        let bit = side + group
        guard mask & (1 << (bit + (group == 24 ? 4 : 12))) == 0 else {
            throw WorldError.invalid(
                "The shape of \(neighbour.name) depends on saved block data. Automatic block connections do not support it yet; use Exact state")
        }
        return mask & (1 << bit) != 0
    }

    package static func wallState(
        _ block: BlockState, above: BlockState, connections: Set<BlockDirection>, preserving fixed: Set<String> = [], dataVersion: Int
    ) throws -> BlockState {
        guard let profile = try profiles.get()[dataVersion], profile.walls.contains(block.name) else {
            throw WorldError.invalid("Automatic wall connections are not verified for \(block.name) in DataVersion \(dataVersion). Use Exact state instead")
        }
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        if let reason = schema.restriction(block) { throw WorldError.invalid(reason) }
        if fixed.isSuperset(of: BlockDirection.horizontal.map(\.rawValue) + ["up"]) { return block }
        let mask = try mask(above, profile: profile, dataVersion: dataVersion)
        guard mask & (1 << 38) == 0 else {
            throw WorldError.invalid("The shape above this wall needs additional block context. Use Exact state instead")
        }
        var properties = block.properties
        for side in BlockDirection.horizontal where !fixed.contains(side.rawValue) {
            properties[side.rawValue] = connections.contains(side) ? (mask & (1 << (32 + side.quarterTurnsFromNorth!)) == 0 ? "low" : "tall") : "none"
        }
        if !fixed.contains("up") {
            let north = properties["north"] ?? "none"
            let east = properties["east"] ?? "none"
            let south = properties["south"] ?? "none"
            let west = properties["west"] ?? "none"
            let isolated = [north, east, south, west].allSatisfy { $0 == "none" }
            let corner = (north == "none") != (south == "none") || (east == "none") != (west == "none")
            let tallPair = north == "tall" && south == "tall" || east == "tall" && west == "tall"
            properties["up"] = (mask & (1 << 37) != 0 || isolated || corner || !tallPair && mask & (1 << 36) != 0) ? "true" : "false"
        }
        return BlockState(name: block.name, properties: properties)
    }

    private static func mask(_ neighbour: BlockState, profile: Profile, dataVersion: Int) throws -> Int {
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        guard let rule = profile.blocks[neighbour.name],
            let definition = schema.definitions?[neighbour.name]
        else { throw WorldError.invalid("Automatic block connections cannot determine the shape of \(neighbour.name)") }
        for (key, value) in neighbour.properties where definition.properties[key]?.contains(value) != true {
            throw WorldError.invalid("Automatic block connections cannot interpret \(neighbour.name)[\(key)=\(value)]")
        }
        let properties = definition.defaults.merging(neighbour.properties, uniquingKeysWith: { _, explicit in explicit })
        let key = properties.keys.sorted().map { $0 + "=" + properties[$0]! }.joined(separator: ",")
        return rule.variants[key] ?? rule.mask
    }
}
