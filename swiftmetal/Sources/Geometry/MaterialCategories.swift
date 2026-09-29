import Foundation

enum MaterialCategories {
    static let natural: Set<String> = ["minecraft:dirt","minecraft:grass_block","minecraft:stone","minecraft:gravel","minecraft:sand","minecraft:coarse_dirt",
                                       "minecraft:podzol","minecraft:mycelium","minecraft:andesite","minecraft:diorite","minecraft:granite","minecraft:clay"]

    static let water: Set<String> = ["minecraft:prismarine","minecraft:prismarine_bricks","minecraft:dark_prismarine","minecraft:sea_lantern","minecraft:kelp",
                                     "minecraft:kelp_plant","minecraft:conduit","minecraft:tube_coral_block","minecraft:brain_coral_block","minecraft:sponge","minecraft:wet_sponge"]

    static let nether: Set<String> = ["minecraft:netherrack","minecraft:nether_bricks","minecraft:blackstone","minecraft:basalt","minecraft:soul_sand","minecraft:soul_soil",
                                      "minecraft:glowstone","minecraft:magma_block","minecraft:crimson_planks","minecraft:warped_planks","minecraft:nether_wart_block","minecraft:shroomlight"]

    static let lights: Set<String> = ["minecraft:torch","minecraft:wall_torch","minecraft:soul_torch","minecraft:soul_wall_torch","minecraft:lantern","minecraft:soul_lantern",
                                      "minecraft:glowstone","minecraft:sea_lantern","minecraft:jack_o_lantern","minecraft:campfire","minecraft:soul_campfire","minecraft:redstone_lamp",
                                      "minecraft:shroomlight","minecraft:beacon","minecraft:end_rod","minecraft:ochre_froglight","minecraft:verdant_froglight","minecraft:pearlescent_froglight"]

    static let families: [(name: String,keys: [String])] = [
        ("glass",["glass"]),
        ("wood",["plank","log","wood","oak","spruce","birch","jungle","acacia","dark_oak","mangrove","cherry","bamboo","crimson","warped"]),
        ("stone",["stone","cobble","brick","andesite","diorite","granite","deepslate","blackstone","basalt","sandstone","quartz","prismarine","terracotta","concrete","netherrack"]),
        ("metal",["iron","copper","gold","netherite","chain"]),
        ("nature",["leaves","grass","dirt","sand","gravel","flower","vine","kelp","coral","mycelium","podzol","moss","sapling","fern","bush","crop","wart","mushroom","lily_pad"]),
        ("functional",["chest","furnace","door","torch","lantern","_bed","table","shelf","barrel","smoker","loom","anvil","brewing","cauldron","hopper","dispenser","dropper",
                       "redstone","lever","button","plate","rail","sign","banner","frame","armor_stand"])
    ]

    static func family(_ name: String) -> String {
        let base = name.split(separator: ":",maxSplits: 1).last.map(String.init) ?? name
        return families.first { family in family.keys.contains { base.contains($0) } }?.name ?? "other"
    }
}
