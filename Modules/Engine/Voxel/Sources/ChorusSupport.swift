import WorldModel

enum ChorusSupport {
    static let stem = "minecraft:chorus_plant"
    static let flower = "minecraft:chorus_flower"
    private static let endStone = "minecraft:end_stone"

    static func stemSurvives(
        on soil: BlockState, at point: BlockPosition, read: (BlockPosition) throws -> BlockState
    ) throws -> Bool {
        let anchored = anchors(soil)
        let enclosed = try !soil.isAir && !read(point + BlockDirection.up.vector).isAir
        if anchored, !enclosed { return true }
        if !anchored, enclosed { return false }
        for direction in BlockDirection.horizontal {
            let neighbor = point + direction.vector
            guard try read(neighbor).name == stem else { continue }
            if enclosed { return false }
            if try anchors(read(neighbor + BlockDirection.down.vector)) { return true }
        }
        return anchored
    }

    static func flowerSurvives(
        on soil: BlockState, at point: BlockPosition, read: (BlockPosition) throws -> BlockState
    ) throws -> Bool {
        if anchors(soil) { return true }
        guard soil.isAir else { return false }
        var hasStem = false
        for direction in BlockDirection.horizontal {
            let neighbor = try read(point + direction.vector)
            if neighbor.name == stem {
                guard !hasStem else { return false }
                hasStem = true
            } else if !neighbor.isAir {
                return false
            }
        }
        return hasStem
    }

    static func connections(
        for plant: BlockState, at point: BlockPosition, sides: [BlockDirection], read: (BlockPosition) throws -> BlockState
    ) throws -> BlockState {
        var properties = plant.properties
        for side in sides {
            let neighbor = try read(point + side.vector)
            let connected = neighbor.name == stem || neighbor.name == flower || side == .down && neighbor.name == endStone
            properties[side.rawValue] = connected ? "true" : "false"
        }
        return BlockState(name: plant.name, properties: properties)
    }

    private static func anchors(_ state: BlockState) -> Bool {
        state.name == stem || state.name == endStone
    }
}
