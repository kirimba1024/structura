import Foundation

package enum FluidKind {
    package static func of(_ state: BlockState) -> Int {
        if state.name == "minecraft:lava" { return 2 }
        if state.properties["waterlogged"] == "true"
            || ["minecraft:water", "minecraft:bubble_column", "minecraft:seagrass", "minecraft:tall_seagrass", "minecraft:kelp", "minecraft:kelp_plant"]
                .contains(state.name)
        {
            return 1
        }
        return 0
    }

}
