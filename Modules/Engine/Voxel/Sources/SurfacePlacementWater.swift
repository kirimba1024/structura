import Formats
import WorldModel

extension SurfacePlacement {
    package static func choice(_ identifier: String, on surface: Surface? = nil) throws -> BlockPattern.Entry {
        let explicit = try BlockState(identifier: identifier)
        var state = try self.state(identifier, on: surface)
        if state.name == "minecraft:redstone_wire" {
            var properties = state.properties
            for side in BlockDirection.horizontal where explicit.properties[side.rawValue] == nil { properties[side.rawValue] = "side" }
            state = BlockState(name: state.name, properties: properties)
        }
        let type = try BlockCatalog.shared.get().blocks[state.name]?.type
        let doubleSlab = state.properties["type"] == "double" && (type == "minecraft:slab" || type == "minecraft:weathering_copper_slab")
        let retainsWater = state.properties["waterlogged"] != nil && explicit.properties["waterlogged"] == nil && !doubleSlab
        let connections = BlockDirection.horizontal.map(\.rawValue) + ["up", "shape"] + (JavaChestConnections.kinds.contains(state.name) ? ["type"] : [])
        return BlockPattern.Entry(state: state, weight: 1, retainsWater: retainsWater,fixedConnections: Set(explicit.properties.keys).intersection(connections))
    }

    package static func waterState(_ choice: BlockPattern.Entry, replacing source: BlockState, dataVersion: Int) throws -> BlockState {
        guard choice.retainsWater else { return choice.state }
        let target = choice.state
        let restores = target.isAir && (source.properties["waterlogged"] == "true" || FluidKind.of(source) == 1 && !["minecraft:water","minecraft:bubble_column"].contains(source.name))
        let fills = target.properties["waterlogged"] == "false" && FluidKind.of(source) == 1
        guard restores || fills else { return target }
        let registry = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        guard registry.definitions?[source.name] != nil else {
            throw WorldError.invalid("Retaining water needs verified properties for \(source.name) in DataVersion \(dataVersion)")
        }
        if let reason = registry.restriction(source) { throw WorldError.invalid(reason) }
        let result: BlockState
        if restores {
            result = BlockState(name: "minecraft:water", properties: ["level": "0"])
        } else {
            var properties = target.properties
            properties["waterlogged"] = "true"
            result = BlockState(name: target.name, properties: properties)
        }
        if let reason = registry.restriction(result) { throw WorldError.invalid(reason) }
        guard registry.definitions?[result.name] != nil else {
            throw WorldError.invalid("Retaining water needs verified properties for \(result.name) in DataVersion \(dataVersion)")
        }
        return result
    }
}
