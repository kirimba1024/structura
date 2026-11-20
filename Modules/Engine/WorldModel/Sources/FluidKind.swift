import Foundation

package enum FluidKind {
    package static func isPure(_ state: BlockState) -> Bool {
        ["minecraft:water", "minecraft:bubble_column", "minecraft:lava"].contains(state.name)
    }

    package static func of(_ state: BlockState) -> Int {
        if state.name == "minecraft:lava" { return 2 }
        if isPure(state) || state.properties["waterlogged"] == "true"
            || ["minecraft:seagrass", "minecraft:tall_seagrass", "minecraft:kelp", "minecraft:kelp_plant"]
                .contains(state.name)
        {
            return 1
        }
        return 0
    }

}
