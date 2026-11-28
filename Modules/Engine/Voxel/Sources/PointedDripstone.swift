import Formats
import WorldModel

enum PointedDripstone {
    static let name = "minecraft:pointed_dripstone"

    static func direction(of state: BlockState) -> BlockDirection {
        state.properties["vertical_direction"] == "down" ? .down : .up
    }

    static func supports(_ anchor: BlockState, facing: BlockDirection, dataVersion: Int) throws -> Bool {
        if anchor.name == name { return direction(of: anchor) == facing }
        return try JavaBlockSupport.supports(anchor, face: facing, dataVersion: dataVersion)
    }

    static func thickness(
        of plant: BlockState, at point: BlockPosition, allowsMerge: Bool, read: (BlockPosition) throws -> BlockState
    ) throws -> String {
        let facing = direction(of: plant)
        let front = try read(point + facing.vector)
        guard front.name == name else { return "tip" }
        let frontThickness = front.properties["thickness"]
        if direction(of: front) != facing {
            return allowsMerge || plant.properties["thickness"] == "tip_merge" || frontThickness == "tip_merge" ? "tip_merge" : "tip"
        }
        if frontThickness == "tip" || frontThickness == "tip_merge" { return "frustum" }
        let back = try read(point + facing.opposite.vector)
        return back.name == name && direction(of: back) == facing ? "middle" : "base"
    }
}
