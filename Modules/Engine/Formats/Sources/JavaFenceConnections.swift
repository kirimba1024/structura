import WorldModel
import Foundation

package enum JavaFenceConnections {
    private struct Rule: Decodable, Sendable {
        let mask: Int
        let variants: [String: Int]
    }
    private struct Profile: Decodable, Sendable {
        let blocks: [String: Rule]
        let wooden: Set<String>
    }
    private static let profiles: Result<[Int: Profile], Error> = Result {
        guard let file = Bundle.module.url(forResource: "JavaFenceConnections.json", withExtension: "gz") else {
            throw WorldError.invalid("Verified fence connection data are missing")
        }
        let decoded = try JSONDecoder().decode([String: Profile].self, from: Inflater.decode(Data(contentsOf: file)))
        guard !decoded.isEmpty else { throw WorldError.invalid("Verified fence connection data are empty") }
        var result: [Int: Profile] = [:]
        for (key, profile) in decoded {
            guard let version = Int(key), !profile.blocks.isEmpty,
                profile.wooden.allSatisfy({ profile.blocks[$0] != nil }),
                profile.blocks.values.allSatisfy({ (0...65535).contains($0.mask) && $0.variants.values.allSatisfy { (0...65535).contains($0) } })
            else { throw WorldError.invalid("Verified fence connection data are invalid") }
            result[version] = profile
        }
        return result
    }

    package static func isFence(_ state: BlockState) throws -> Bool {
        if state.name == "minecraft:nether_brick_fence" { return true }
        guard state.name.hasSuffix("_fence") else { return false }
        return try profiles.get().values.contains { $0.wooden.contains(state.name) }
    }

    package static func connects(_ fence: BlockState, to neighbour: BlockState, direction: BlockDirection, dataVersion: Int) throws -> Bool {
        guard let profile = try profiles.get()[dataVersion] else {
            throw WorldError.invalid("Automatic fence connections are not verified for DataVersion \(dataVersion). Use Exact state instead")
        }
        let group: Int
        if profile.wooden.contains(fence.name) { group = 0 }
        else if fence.name == "minecraft:nether_brick_fence" { group = 4 }
        else { throw WorldError.invalid("Automatic connections do not support \(fence.name)") }
        guard let side = direction.quarterTurnsFromNorth else { throw WorldError.invalid("Fence connections need a horizontal direction") }
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        if let reason = schema.restriction(fence) { throw WorldError.invalid(reason) }
        guard let rule = profile.blocks[neighbour.name],
            let definition = schema.definitions?[neighbour.name]
        else { throw WorldError.invalid("Automatic fence connections cannot determine the shape of \(neighbour.name)") }
        for (key, value) in neighbour.properties where definition.properties[key]?.contains(value) != true {
            throw WorldError.invalid("Automatic fence connections cannot interpret \(neighbour.name)[\(key)=\(value)]")
        }
        let properties = definition.defaults.merging(neighbour.properties, uniquingKeysWith: { _, explicit in explicit })
        let key = properties.keys.sorted().map { $0 + "=" + properties[$0]! }.joined(separator: ",")
        let mask = rule.variants[key] ?? rule.mask, bit = side + group
        guard mask & (1 << (bit + 8)) == 0 else {
            throw WorldError.invalid("The shape of \(neighbour.name) depends on saved block data. Automatic fence connections do not support it yet; use Exact state")
        }
        return mask & (1 << bit) != 0
    }
}
