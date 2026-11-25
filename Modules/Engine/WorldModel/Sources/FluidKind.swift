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

    package static func tickIdentifier(_ state: BlockState) -> String? {
        guard state.name.hasPrefix("minecraft:") else { return nil }
        switch of(state) {
        case 0: return nil
        case 2:
            let flowing = state.properties["level"].map { $0 != "0" } ?? false
            return flowing ? "minecraft:flowing_lava" : "minecraft:lava"
        default:
            return state.name == "minecraft:water" && state.properties["level"].map({ $0 != "0" }) == true ? "minecraft:flowing_water" : "minecraft:water"
        }
    }

}
