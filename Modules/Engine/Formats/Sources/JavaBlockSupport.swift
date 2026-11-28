import Foundation
import WorldModel

package enum JavaBlockSupport {
    private struct Rule: Decodable, Sendable {
        let mask: Int
        let variants: [String: Int]
    }

    private static let profiles: Result<[Int: [String: Rule]], Error> = Result {
        guard let file = Bundle.module.url(forResource: "JavaBlockSupport.json", withExtension: "gz") else {
            throw WorldError.invalid("Verified block support data are missing")
        }
        let decoded = try JSONDecoder().decode([String: [String: Rule]].self, from: Inflater.decode(Data(contentsOf: file)))
        let maskRange = 0..<(1 << 50)
        var profiles: [Int: [String: Rule]] = [:]
        for (key, rules) in decoded {
            guard let version = Int(key), !rules.isEmpty,
                rules.values.allSatisfy({ maskRange.contains($0.mask) && $0.variants.values.allSatisfy { maskRange.contains($0) } })
            else { throw WorldError.invalid("Verified block support data are invalid") }
            profiles[version] = rules
        }
        guard !profiles.isEmpty else { throw WorldError.invalid("Verified block support data are empty") }
        return profiles
    }

    private static func mask(_ block: BlockState, dataVersion: Int) throws -> Int {
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        guard let definition = schema.definitions?[block.name], let rule = try profiles.get()[dataVersion]?[block.name],
            schema.restriction(block) == nil
        else { throw WorldError.invalid("Automatic supports need known properties for \(block.name) in DataVersion \(dataVersion)") }
        let properties = definition.defaults.merging(block.properties, uniquingKeysWith: { _, explicit in explicit })
        let key = properties.keys.sorted().map { $0 + "=" + properties[$0]! }.joined(separator: ",")
        return rule.variants[key] ?? rule.mask
    }

    package static func supports(_ block: BlockState, face: BlockDirection, center: Bool = false, dataVersion: Int) throws -> Bool {
        let directions: [BlockDirection] = [.north, .east, .south, .west, .up, .down]
        let index = directions.firstIndex(of: face)!
        let mask = try mask(block, dataVersion: dataVersion)
        guard mask & (1 << (index + (center ? 22 : 9))) == 0 else {
            throw WorldError.invalid("The support face of \(block.name) needs additional block context. Use Exact state instead")
        }
        return mask & (1 << (index + (center ? 16 : 0))) != 0
    }

    package static func isSolid(_ block: BlockState, dataVersion: Int) throws -> Bool { try mask(block, dataVersion: dataVersion) & (1 << 6) != 0 }
    package static func isLiquid(_ block: BlockState, dataVersion: Int) throws -> Bool { try mask(block, dataVersion: dataVersion) & (1 << 7) != 0 }

    package static func renderProperties(_ block: BlockState, dataVersion: Int) throws -> (solid: Bool, luminance: UInt8, motionBlocking: Bool?) {
        let value = try mask(block, dataVersion: dataVersion)
        guard value & (1 << 44) != 0 else { throw WorldError.invalid("Verified luminance is unavailable for \(block.name)") }
        return (value & (1 << 6) != 0, UInt8(value >> 40 & 15), value & (1 << 46) != 0 ? value & (1 << 45) != 0 : nil)
    }

    package static func isOpaque(_ block: BlockState, dataVersion: Int) throws -> Bool {
        let mask = try mask(block, dataVersion: dataVersion)
        guard mask & (1 << 15) == 0 else {
            throw WorldError.invalid("The plant's support needs additional block context. Use Exact state instead")
        }
        return mask & (1 << 8) != 0
    }

    package static func supportsSeaPickles(_ block: BlockState, dataVersion: Int) throws -> Bool {
        let value = try mask(block, dataVersion: dataVersion)
        guard value & (1 << 49) != 0 else { throw WorldError.invalid("Verified sea pickle support data are missing") }
        guard value & (1 << 48) == 0 else {
            throw WorldError.invalid("The sea pickle's support needs additional block context. Use Exact state instead")
        }
        return value & (1 << 47) != 0
    }

    package static func canAttach(to block: BlockState, face: BlockDirection, dataVersion: Int) throws -> Bool {
        let directions: [BlockDirection] = [.north, .east, .south, .west, .up, .down]
        let index = directions.firstIndex(of: face)!
        let mask = try mask(block, dataVersion: dataVersion)
        let supportUnknown = mask & (1 << (9 + index)) != 0
        let collisionUnknown = mask & (1 << (34 + index)) != 0
        if !supportUnknown && mask & (1 << index) != 0 || !collisionUnknown && mask & (1 << (28 + index)) != 0 { return true }
        guard !supportUnknown, !collisionUnknown else {
            throw WorldError.invalid("The attachment face of \(block.name) needs additional block context. Use Exact state instead")
        }
        return false
    }
}
