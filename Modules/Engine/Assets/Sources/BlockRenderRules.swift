import CryptoKit
import Formats
import Foundation
import Minecraft
import WorldModel

package struct BlockRenderRule: Sendable {
    package let surface: BlockSurface
    package let canOcclude: Bool
    package let skipDirections: UInt8
    package let pane: Bool

    package func joinDirections(_ state: BlockState) -> UInt8 {
        guard pane else { return skipDirections }
        return ["west", "east", "down", "up", "north", "south"].enumerated().reduce(skipDirections) { mask, side in
            state.properties[side.element] == "true" ? mask | UInt8(1 << side.offset) : mask
        }
    }

    package func skips(_ state: BlockState, neighbor: BlockState, side: Int) -> Bool {
        guard state.name == neighbor.name, (0..<6).contains(side) else { return false }
        return joinDirections(state) & UInt8(1 << side) != 0 && joinDirections(neighbor) & UInt8(1 << (side ^ 1)) != 0
    }
}

package struct BlockRenderRules: Sendable {
    private struct Profile: Decodable {
        let version: String
        let clientSHA1: String
        let groups: [Group]
        struct Group: Decodable {
            let surface: BlockSurface
            let canOcclude: Bool
            let skipDirections: UInt8
            let pane: Bool
            let blocks: [String]
        }
    }
    private static let java1211 = Result { () throws -> Self in
        guard let url = AssetsResources.bundle.url(forResource: "BlockRenderRules", withExtension: "json") else {
            throw WorldError.invalid("Block surface rules are missing")
        }
        let data = try Data(contentsOf: url)
        let profile = try JSONDecoder().decode(Profile.self, from: data)
        guard profile.version == "1.21.1", profile.clientSHA1 == "30c73b1c5da787909b2f73340419fdf13b9def88" else {
            throw WorldError.invalid("Unsupported block surface rules")
        }
        var rules: [String: BlockRenderRule] = [:]
        for group in profile.groups {
            guard group.skipDirections < 64 else { throw WorldError.invalid("Invalid neighbor directions") }
            let rule = BlockRenderRule(surface: group.surface, canOcclude: group.canOcclude, skipDirections: group.skipDirections, pane: group.pane)
            for id in group.blocks {
                guard id.hasPrefix("minecraft:"), rules.updateValue(rule, forKey: id) == nil else {
                    throw WorldError.invalid("Duplicate or invalid block surface rule")
                }
            }
        }
        guard rules.count == 1060 else { throw WorldError.invalid("Incomplete block surface rules") }
        return Self(version: profile.version, rules: rules, fingerprint: Data(SHA256.hash(data: data)))
    }
    package let version: String
    package let rules: [String: BlockRenderRule]
    package let fingerprint: Data

    package func fluidSolid(_ state: BlockState) -> Bool? {
        guard version == "1.21.1" else { return nil }
        return try? JavaBlockSupport.isSolid(state, dataVersion: MinecraftTarget.dataVersion)
    }

    package func renderProperties(_ state: BlockState) -> (solid: Bool, luminance: UInt8, motionBlocking: Bool?)? {
        guard version == "1.21.1" else { return nil }
        return try? JavaBlockSupport.renderProperties(state, dataVersion: MinecraftTarget.dataVersion)
    }

    package func unsupportedModels(_ ids: some Sequence<String>) -> [String] {
        let entityModels: Set<String> = ["minecraft:item_frame", "minecraft:glow_item_frame"]
        return ids.filter { rules[$0] == nil && !entityModels.contains($0) }.sorted()
    }

    package static func load(version: String) throws -> Self? {
        version == "1.21.1" ? try java1211.get() : nil
    }
}
