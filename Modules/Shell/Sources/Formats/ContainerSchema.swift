import WorldModel
import Foundation

enum ContainerSchema {
    private static let blockSlots: [String: Int] = [
        "minecraft:chest":27,"minecraft:trapped_chest":27,"minecraft:barrel":27,"minecraft:shulker_box":27,
        "minecraft:hopper":5,"minecraft:furnace":3,"minecraft:blast_furnace":3,"minecraft:smoker":3,
        "minecraft:dispenser":9,"minecraft:dropper":9,"minecraft:crafter":9,"minecraft:brewing_stand":5
    ]
    private static let entitySlots = ["minecraft:chest_minecart":27,"minecraft:hopper_minecart":5]

    static func capacity(for identifier: String) -> Int? { blockSlots[identifier] ?? entitySlots[identifier] }

    static func isBlock(_ state: BlockState) -> Bool { blockSlots[BlockEntityType.id(for: state)] != nil }
}
