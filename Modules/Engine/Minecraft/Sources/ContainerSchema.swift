import Foundation

package enum ContainerSchema {
    private static let blockSlots: [String: Int] = [
        "minecraft:chest": 27, "minecraft:trapped_chest": 27, "minecraft:barrel": 27, "minecraft:shulker_box": 27,
        "minecraft:hopper": 5, "minecraft:furnace": 3, "minecraft:blast_furnace": 3, "minecraft:smoker": 3,
        "minecraft:dispenser": 9, "minecraft:dropper": 9, "minecraft:crafter": 9, "minecraft:brewing_stand": 5,
    ]
    private static let entitySlots = ["minecraft:chest_minecart": 27, "minecraft:hopper_minecart": 5]

    package static func isBlock(identifier: String) -> Bool { blockSlots[identifier] != nil }

    package static func capacity(for identifier: String) -> Int? { blockSlots[identifier] ?? entitySlots[identifier] }

    package static func slots(for identifier: String, dataVersion: Int, chested: Bool = false, strength: Int = 0) -> Range<Int>? {
        if let count = capacity(for: identifier) { return 0..<count }
        let count: Int
        switch identifier {
        case "minecraft:donkey", "minecraft:mule": count = chested ? 15 : 0
        case "minecraft:llama", "minecraft:trader_llama": count = chested ? 3 * min(5, max(1, strength)) : 0
        default: return nil
        }
        let start = dataVersion < 3837 ? 2 : 0
        return start..<(start + count)
    }

}
