import Foundation
import WorldModel

package enum JavaCircuitConnections {
    private struct Rule: Decodable, Sendable {
        let mask: Int
        let variants: [String: Int]
    }
    private struct Profile: Decodable, Sendable {
        let blocks: [String: Rule]
    }
    private static let profiles: Result<[Int: Profile], Error> = Result {
        guard let file = Bundle.module.url(forResource: "JavaCircuitConnections.json", withExtension: "gz") else {
            throw WorldError.invalid("Verified circuit connection data are missing")
        }
        let decoded = try JSONDecoder().decode([String: Profile].self, from: Inflater.decode(Data(contentsOf: file)))
        var result: [Int: Profile] = [:]
        for (key, profile) in decoded {
            guard let version = Int(key), !profile.blocks.isEmpty,
                profile.blocks.values.allSatisfy({ (0...0x3FFFFFF).contains($0.mask) && $0.variants.values.allSatisfy { (0...0x3FFFFFF).contains($0) } })
            else { throw WorldError.invalid("Verified circuit connection data are invalid") }
            result[version] = profile
        }
        guard !result.isEmpty else { throw WorldError.invalid("Verified circuit connection data are empty") }
        return result
    }
    package static func properties(_ block: BlockState, dataVersion: Int) throws -> [String: String] {
        guard try profiles.get()[dataVersion] != nil else {
            throw WorldError.invalid("Automatic circuit shapes are not verified for DataVersion \(dataVersion). Use Exact state instead")
        }
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        guard let definition = schema.definitions?[block.name] else {
            throw WorldError.invalid("Automatic circuit shapes cannot determine the block type of \(block.name). Use Exact state instead")
        }
        if let reason = schema.restriction(block) { throw WorldError.invalid(reason) }
        return definition.defaults.merging(block.properties, uniquingKeysWith: { _, explicit in explicit })
    }
    private static func mask(_ block: BlockState, dataVersion: Int) throws -> Int {
        let properties = try properties(block, dataVersion: dataVersion)
        guard let rule = try profiles.get()[dataVersion]?.blocks[block.name] else {
            throw WorldError.invalid("Automatic circuit shapes cannot interpret \(block.name)")
        }
        let key = properties.keys.sorted().map { $0 + "=" + properties[$0]! }.joined(separator: ",")
        return rule.variants[key] ?? rule.mask
    }
    package static func conducts(_ block: BlockState, dataVersion: Int) throws -> Bool {
        let mask = try mask(block, dataVersion: dataVersion)
        guard mask & (1 << 11) == 0 else {
            throw WorldError.invalid("Circuit connections need additional saved block context for \(block.name). Use Exact state instead")
        }
        return mask & (1 << 5) != 0
    }
    package static func isSignalSource(_ block: BlockState, dataVersion: Int) throws -> Bool {
        try mask(block, dataVersion: dataVersion) & (1 << 25) != 0
    }
    package static func wire(
        _ block: BlockState, at point: BlockPosition, preserving fixed: Set<String> = [], dataVersion: Int,
        neighbour: (BlockPosition) throws -> BlockState
    ) throws -> BlockState {
        guard block.name == "minecraft:redstone_wire" else { throw WorldError.invalid("Automatic wire shapes need redstone dust") }
        let original = try properties(block, dataVersion: dataVersion)
        let sides = BlockDirection.horizontal
        if fixed.isSuperset(of: sides.map(\.rawValue)) { return block }
        let rise = try !conducts(neighbour(point + BlockDirection.up.vector), dataVersion: dataVersion)
        var connections: [BlockDirection: String] = [:]
        for side in sides {
            if fixed.contains(side.rawValue) {
                connections[side] = original[side.rawValue]
                continue
            }
            let next = point + side.vector
            let block = try neighbour(next)
            let mask = try mask(block, dataVersion: dataVersion)
            guard mask & (1 << 11) == 0 else {
                throw WorldError.invalid("Wire connections need additional saved block context for \(block.name). Use Exact state instead")
            }
            let index = side.quarterTurnsFromNorth!
            if rise, mask & (1 << 6) != 0, try self.mask(neighbour(next + BlockDirection.up.vector), dataVersion: dataVersion) & (1 << 4) != 0 {
                connections[side] = mask & (1 << (7 + index)) != 0 ? "up" : "side"
            } else if mask & (1 << index) != 0 {
                connections[side] = "side"
            } else if mask & (1 << 5) == 0, try self.mask(neighbour(next + BlockDirection.down.vector), dataVersion: dataVersion) & (1 << 4) != 0 {
                connections[side] = "side"
            } else {
                connections[side] = "none"
            }
        }
        let dot = sides.allSatisfy { original[$0.rawValue] == "none" }
        if !dot || connections.values.contains(where: { $0 != "none" }) {
            let northSouth = connections[.north] != "none" || connections[.south] != "none"
            let eastWest = connections[.east] != "none" || connections[.west] != "none"
            for side in sides where !fixed.contains(side.rawValue) && connections[side] == "none" {
                if side == .north || side == .south ? !eastWest : !northSouth { connections[side] = "side" }
            }
        }
        var properties = block.properties
        for side in sides where !fixed.contains(side.rawValue) { properties[side.rawValue] = connections[side] }
        return BlockState(name: block.name, properties: properties)
    }
    package static func hasSignal(at point: BlockPosition, dataVersion: Int, neighbour: (BlockPosition) throws -> BlockState) throws -> Bool {
        let directions: [BlockDirection] = [.north, .east, .south, .west, .up, .down]
        func emits(_ block: BlockState, at position: BlockPosition, direction: BlockDirection, direct: Bool) throws -> Bool {
            let mask = try mask(block, dataVersion: dataVersion)
            if block.name == "minecraft:redstone_wire" {
                let values = try properties(block, dataVersion: dataVersion)
                guard (Int(values["power"] ?? "0") ?? 0) > 0, direction != .down else { return false }
                if direction == .up { return true }
                return try wire(block, at: position, dataVersion: dataVersion, neighbour: neighbour).properties[direction.opposite.rawValue] != "none"
            }
            guard mask & (1 << 24) == 0 else {
                throw WorldError.invalid("The rail junction needs saved signal data for \(block.name). Use an explicit rail shape instead")
            }
            let side = directions.firstIndex(of: direction)!
            return mask & (1 << ((direct ? 18 : 12) + side)) != 0
        }
        var unknown: Error?
        for direction in directions {
            do {
                let next = point + direction.vector
                let block = try neighbour(next)
                if try emits(block, at: next, direction: direction, direct: false) { return true }
                if try conducts(block, dataVersion: dataVersion) {
                    for side in directions {
                        let position = next + side.vector
                        do { if try emits(neighbour(position), at: position, direction: side, direct: true) { return true } } catch is CancellationError {
                            throw CancellationError()
                        } catch { unknown = error }
                    }
                }
            } catch is CancellationError { throw CancellationError() } catch { unknown = error }
        }
        if let unknown { throw unknown }
        return false
    }
}
