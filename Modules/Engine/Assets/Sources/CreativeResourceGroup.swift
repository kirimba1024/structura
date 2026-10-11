import Minecraft
import Foundation

package enum CreativeResourceGroup: String,CaseIterable,Sendable {
    case building = "Building Blocks",colored = "Colored Blocks",natural = "Natural Blocks"
    case functional = "Functional Blocks",redstone = "Redstone Blocks",other = "Other",technical = "Technical"

    package var icon: String {
        switch self {
        case .building: "minecraft:bricks"
        case .colored: "minecraft:cyan_wool"
        case .natural: "minecraft:grass_block"
        case .functional: "minecraft:crafting_table"
        case .redstone: "minecraft:redstone_block"
        case .other: "minecraft:chest"
        case .technical: "minecraft:command_block"
        }
    }

    package static func groups(_ entry: ResourceGuide.Entry) -> Set<Self> {
        guard entry.id.hasPrefix("minecraft:"),entry.kinds.contains("block") else { return [.other] }
        let id = entry.id.minecraftPath,tags = Set(entry.tags.map(\.minecraftPath))
        if technicalBlocks.contains(id) { return [.technical] }
        var result = Set<Self>()
        let colors = ["white","orange","magenta","light_blue","yellow","lime","pink","gray","light_gray","cyan","purple","blue","brown","green","red","black"]
        let coloredMaterials: Set<String> = ["wool","carpet","terracotta","glazed_terracotta","concrete","concrete_powder","stained_glass","stained_glass_pane","bed","banner","wall_banner","candle","candle_cake","shulker_box"]
        if colors.contains(where: { id.hasPrefix($0+"_") && coloredMaterials.contains(String(id.dropFirst($0.count+1))) }) || ["terracotta","glass","glass_pane","tinted_glass"].contains(id) { result.insert(.colored) }
        let naturalTags: Set<String> = ["logs","logs_that_burn","leaves","saplings","flowers","small_flowers","tall_flowers","dirt","sand","ice","snow","crops","coral_blocks","corals","wall_corals","base_stone_overworld","base_stone_nether"]
        let naturalEnds = ["_ore","_log","_wood","_stem","_hyphae","_leaves","_sapling","_flower","_mushroom","_fungus","_coral","_coral_block","_coral_fan","_coral_wall_fan","_roots","_vines","_tulip","_bush"]
        if !tags.isDisjoint(with: naturalTags) || naturalEnds.contains(where: id.hasSuffix) || naturalBlocks.contains(id) { result.insert(.natural) }
        let functionalEnds = ["_sign","_wall_sign","_hanging_sign","_wall_hanging_sign","_bed","_banner","_wall_banner","_candle","_candle_cake","_shulker_box","_torch","_wall_torch","_lantern","_campfire","_head","_skull"]
        if functionalEnds.contains(where: id.hasSuffix) || functionalBlocks.contains(id) { result.insert(.functional) }
        let redstoneEnds = ["_button","_pressure_plate","_door","_trapdoor","_fence_gate","_rail"]
        if redstoneEnds.contains(where: id.hasSuffix) || redstoneBlocks.contains(id) { result.insert(.redstone) }
        if result.isEmpty { result.insert(.building) }
        return result
    }

    private static let technicalBlocks: Set<String> = ["air","cave_air","void_air","barrier","light","structure_void","structure_block","jigsaw","command_block","chain_command_block","repeating_command_block","moving_piston","piston_head","nether_portal","end_portal","end_gateway","spawner","trial_spawner","vault","petrified_oak_slab"]
    private static let naturalBlocks: Set<String> = ["stone","granite","diorite","andesite","deepslate","tuff","calcite","dripstone_block","pointed_dripstone","grass_block","dirt","coarse_dirt","rooted_dirt","podzol","mycelium","mud","clay","gravel","sand","red_sand","sandstone","red_sandstone","snow","snow_block","powder_snow","ice","packed_ice","blue_ice","moss_block","moss_carpet","cactus","sugar_cane","bamboo","bamboo_sapling","dead_bush","short_grass","tall_grass","fern","large_fern","seagrass","tall_seagrass","kelp","kelp_plant","vine","lily_pad","azalea","flowering_azalea","spore_blossom","pink_petals","dandelion","poppy","blue_orchid","allium","azure_bluet","oxeye_daisy","cornflower","lily_of_the_valley","sunflower","lilac","rose_bush","peony","wither_rose","torchflower","pitcher_plant","wheat","carrots","potatoes","beetroots","nether_wart","pumpkin","carved_pumpkin","melon","sweet_berry_bush","cocoa","netherrack","soul_sand","soul_soil","basalt","blackstone","end_stone","obsidian","crying_obsidian","magma_block","amethyst_block","budding_amethyst","amethyst_cluster","sculk","sculk_vein","sculk_catalyst","sponge","wet_sponge","water","lava","turtle_egg","frogspawn","sniffer_egg"]
    private static let functionalBlocks: Set<String> = ["crafting_table","furnace","blast_furnace","smoker","chest","trapped_chest","ender_chest","barrel","shulker_box","anvil","chipped_anvil","damaged_anvil","enchanting_table","brewing_stand","cauldron","water_cauldron","lava_cauldron","powder_snow_cauldron","composter","stonecutter","grindstone","smithing_table","cartography_table","fletching_table","loom","lectern","bookshelf","chiseled_bookshelf","decorated_pot","flower_pot","torch","wall_torch","lantern","campfire","candle","candle_cake","cake","ladder","scaffolding","bell","beacon","conduit","respawn_anchor","lodestone","end_portal_frame","bee_nest","beehive","jukebox"]
    private static let redstoneBlocks: Set<String> = ["redstone_block","redstone_wire","redstone_torch","redstone_wall_torch","repeater","comparator","lever","tripwire","tripwire_hook","piston","sticky_piston","slime_block","honey_block","observer","dispenser","dropper","hopper","target","redstone_lamp","daylight_detector","note_block","rail","powered_rail","detector_rail","activator_rail","tnt","crafter","sculk_sensor","calibrated_sculk_sensor","sculk_shrieker"]
}
