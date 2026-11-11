import Assets
import Foundation
import WorldModel

package enum MaterialCategories {
    package static let water: Set<String> = [
        "minecraft:prismarine",
        "minecraft:prismarine_bricks",
        "minecraft:dark_prismarine",
        "minecraft:sea_lantern",
        "minecraft:kelp",
        "minecraft:kelp_plant",
        "minecraft:conduit",
        "minecraft:tube_coral_block",
        "minecraft:brain_coral_block",
        "minecraft:sponge",
        "minecraft:wet_sponge",
    ]

    package static let nether: Set<String> = [
        "minecraft:netherrack",
        "minecraft:nether_bricks",
        "minecraft:blackstone",
        "minecraft:basalt",
        "minecraft:soul_sand",
        "minecraft:soul_soil",
        "minecraft:glowstone",
        "minecraft:magma_block",
        "minecraft:crimson_planks",
        "minecraft:warped_planks",
        "minecraft:nether_wart_block",
        "minecraft:shroomlight",
    ]

    package static let families: [(name: String, keys: [String])] = [
        ("glass", ["glass"]),
        (
            "stone",
            [
                "stone", "cobble", "brick", "andesite", "diorite", "granite", "deepslate", "blackstone", "basalt",
                "sandstone", "quartz", "prismarine", "terracotta", "concrete", "netherrack",
            ]
        ),
        ("metal", ["iron", "copper", "gold", "netherite", "chain"]),
        (
            "nature",
            [
                "leaves", "grass", "dirt", "sand", "gravel", "flower", "vine", "kelp", "coral", "mycelium", "podzol",
                "moss", "sapling", "fern", "bush", "crop", "wart", "mushroom", "lily_pad",
            ]
        ),
        (
            "functional",
            [
                "chest", "furnace", "door", "torch", "lantern", "_bed", "table", "shelf", "barrel", "smoker", "loom",
                "anvil", "brewing", "cauldron", "hopper", "dispenser", "dropper", "redstone", "lever", "button",
                "plate", "rail", "sign", "banner", "frame", "armor_stand",
            ]
        ),
    ]

    package static func family(_ name: String, guide: ResourceGuide? = nil) -> String {
        let traits = BlockTraits(BlockState(name: name, properties: [:]), guide: guide)
        if traits.foliage { return "nature" }
        if traits.wood { return "wood" }
        let base = name.split(separator: ":", maxSplits: 1).last.map(String.init) ?? name
        return families.first { family in family.keys.contains { base.contains($0) } }?.name ?? "other"
    }
}
