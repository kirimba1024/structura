import Minecraft
import WorldModel

package enum JavaChestConnections {
    package static let kinds: Set<String> = ["minecraft:chest", "minecraft:trapped_chest"]
    package static func isVerified(dataVersion: Int) -> Bool { [3700, 3837, MinecraftTarget.dataVersion].contains(dataVersion) }

    private static func pose(_ state: BlockState, version: Int) throws -> (facing: BlockDirection, type: String) {
        guard isVerified(dataVersion: version), kinds.contains(state.name),
            let definition = try JavaBlockRegistry.schema(dataVersion: version).definitions?[state.name]
        else {
            throw WorldError.invalid("Automatic chest connections are not verified for \(state.name) in DataVersion \(version). Use Exact state instead")
        }
        let properties = definition.defaults.merging(state.properties, uniquingKeysWith: { _, saved in saved })
        guard let facing = properties["facing"].flatMap(BlockDirection.init(rawValue:)), facing.quarterTurnsFromNorth != nil,
            let type = properties["type"], ["single", "left", "right"].contains(type)
        else {
            throw WorldError.invalid("Automatic chest connections need a known horizontal facing and single/left/right type")
        }
        return (facing, type)
    }

    package static func connectedDirection(_ state: BlockState, dataVersion: Int) throws -> BlockDirection {
        let value = try pose(state, version: dataVersion)
        return value.facing.rotatedY(value.type == "left" ? 1 : -1)
    }

    package static func placement(
        _ state: BlockState, replacing previous: BlockState? = nil, dataVersion: Int,
        neighbour: (BlockDirection) throws -> BlockState
    ) throws -> BlockState {
        let value = try pose(state, version: dataVersion)
        if let previous, previous.name == state.name {
            let old = try pose(previous, version: dataVersion)
            if old.type != "single", old.facing == value.facing {
                let direction = try connectedDirection(previous, dataVersion: dataVersion)
                var properties = state.properties
                properties["type"] = "single"
                let single = BlockState(name: state.name, properties: properties)
                let restored = try reconciled(single, direction: direction, neighbour: neighbour(direction), dataVersion: dataVersion)
                if restored.properties["type"] != "single" { return restored }
            }
        }
        var type = "single"
        for (direction, candidate) in [(value.facing.rotatedY(1), "left"), (value.facing.rotatedY(-1), "right")] {
            let other = try neighbour(direction)
            guard other.name == state.name else { continue }
            let pose = try pose(other, version: dataVersion)
            if pose.type == "single", pose.facing == value.facing {
                type = candidate
                break
            }
        }
        var properties = state.properties
        properties["type"] = type
        return BlockState(name: state.name, properties: properties)
    }

    package static func updated(_ state: BlockState, direction: BlockDirection, neighbour: BlockState, dataVersion: Int) throws -> BlockState {
        let value = try pose(state, version: dataVersion)
        var type = value.type
        if neighbour.name == state.name, direction.quarterTurnsFromNorth != nil {
            let other = try pose(neighbour, version: dataVersion)
            if type == "single", other.type != "single", value.facing == other.facing,
                try connectedDirection(neighbour, dataVersion: dataVersion) == direction.opposite
            {
                type = other.type == "left" ? "right" : "left"
            }
        } else if try connectedDirection(state, dataVersion: dataVersion) == direction {
            type = "single"
        }
        guard type != value.type else { return state }
        var properties = state.properties
        properties["type"] = type
        return BlockState(name: state.name, properties: properties)
    }

    package static func reconciled(_ state: BlockState, direction: BlockDirection, neighbour: BlockState, dataVersion: Int) throws -> BlockState {
        let value = try updated(state, direction: direction, neighbour: neighbour, dataVersion: dataVersion)
        let current = try pose(value, version: dataVersion)
        guard current.type != "single", try connectedDirection(value, dataVersion: dataVersion) == direction else { return value }
        if neighbour.name == value.name {
            let other = try pose(neighbour, version: dataVersion)
            if other.facing == current.facing, other.type == (current.type == "left" ? "right" : "left"),
                try connectedDirection(neighbour, dataVersion: dataVersion) == direction.opposite
            {
                return value
            }
        }
        var properties = value.properties
        properties["type"] = "single"
        return BlockState(name: value.name, properties: properties)
    }
}
