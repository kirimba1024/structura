import WorldModel

package enum JavaStairConnections {
    package static func state(_ block: BlockState, dataVersion: Int, neighbour: (BlockDirection) throws -> BlockState) throws -> BlockState {
        let kinds = try JavaHorizontalConnections.stairKinds(dataVersion: dataVersion)
        let schema = try JavaBlockRegistry.schema(dataVersion: dataVersion)
        func orientation(_ value: BlockState) throws -> (facing: BlockDirection, half: String)? {
            guard let definition = schema.definitions?[value.name] else {
                throw WorldError.invalid("Automatic stair shapes cannot determine the block type of \(value.name). Use an explicit shape instead")
            }
            if let reason = schema.restriction(value) { throw WorldError.invalid(reason) }
            guard kinds.contains(value.name) else { return nil }
            let properties = definition.defaults.merging(value.properties, uniquingKeysWith: { _, explicit in explicit })
            guard let facing = properties["facing"].flatMap(BlockDirection.init(rawValue:)), facing.quarterTurnsFromNorth != nil,
                let half = properties["half"], half == "bottom" || half == "top"
            else {
                throw WorldError.invalid("Automatic stair shapes need a known horizontal facing and half")
            }
            return (facing, half)
        }
        guard let original = try orientation(block) else { throw WorldError.invalid("Automatic stair shapes do not support \(block.name)") }
        func different(at direction: BlockDirection) throws -> Bool {
            guard let other = try orientation(neighbour(direction)) else { return true }
            return other.facing != original.facing || other.half != original.half
        }
        var shape = "straight"
        if let front = try orientation(neighbour(original.facing)), front.half == original.half,
            front.facing.quarterTurnsFromNorth! % 2 != original.facing.quarterTurnsFromNorth! % 2,
            try different(at: front.facing.opposite)
        {
            shape = front.facing == original.facing.rotatedY(-1) ? "outer_left" : "outer_right"
        } else if let back = try orientation(neighbour(original.facing.opposite)), back.half == original.half,
            back.facing.quarterTurnsFromNorth! % 2 != original.facing.quarterTurnsFromNorth! % 2,
            try different(at: back.facing)
        {
            shape = back.facing == original.facing.rotatedY(-1) ? "inner_left" : "inner_right"
        }
        var properties = block.properties
        properties["shape"] = shape
        return BlockState(name: block.name, properties: properties)
    }
}
