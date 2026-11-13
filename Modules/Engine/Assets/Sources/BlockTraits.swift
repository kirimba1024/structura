import Formats
import Foundation
import Minecraft
import WorldModel

package struct BlockTraits: Sendable {
    package let ground: Bool
    package let landscape: Bool
    package let foliage: Bool
    package let leaves: Bool
    package let crop: Bool
    package let ore: Bool
    package let log: Bool
    package let wood: Bool
    package let light: Bool
    package let crossPlant: Bool
    package let groundPlant: Bool

    package init(_ state: BlockState, guide: ResourceGuide? = nil) {
        let identifier = ResourceIdentifier(state.name)
        let path = identifier.path
        let vanilla = state.name.hasPrefix("minecraft:")
        let tags = Set(guide?.entry(state.name)?.tags(for: "block") ?? [])
        func tagged(_ names: Set<String>) -> Bool { names.contains { tags.contains("minecraft:" + $0) } }
        ore =
            vanilla && (path.hasSuffix("_ore") || path == "ancient_debris")
            || tags.contains {
                let name = ResourceIdentifier($0).path
                return name == "ores" || name.hasSuffix("_ores") || name.hasPrefix("ores/")
            }
        crop = vanilla && Self.crops.contains(path) || tagged(["crops"])
        leaves = vanilla && path.hasSuffix("_leaves") || tagged(["leaves"])
        foliage =
            leaves || vanilla && (path.hasSuffix("_sapling") || Self.plants.contains(path))
            || tagged(["leaves", "saplings", "flowers", "small_flowers", "tall_flowers", "replaceable_plants", "crops"])
        ground =
            !state.isAir && !state.isOmitted && state.name != "minecraft:bedrock"
            && (vanilla && (Self.groundNames.contains(path) || path.hasSuffix("_ore"))
                || tagged(["base_stone_overworld", "base_stone_nether", "dirt", "sand"]))
        log = vanilla && (path.hasSuffix("_log") || path.hasSuffix("_stem") && !crop || path.hasSuffix("_hyphae")) || tagged(["logs"])
        wood =
            log
            || tagged([
                "planks", "wooden_stairs", "wooden_slabs", "wooden_fences", "fence_gates", "wooden_doors", "wooden_trapdoors", "wooden_buttons",
                "wooden_pressure_plates", "signs", "all_hanging_signs",
            ])
            || vanilla
                && (Self.woodNames.contains(path)
                    || Self.woodPrefixes.contains { prefix in
                        path.hasPrefix(prefix + "_") && Self.woodSuffixes.contains { path.hasSuffix("_" + $0) }
                    })
        light = Self.isLight(path, vanilla: vanilla)
        groundPlant = foliage && !leaves && !path.contains("vine") && !path.contains("lichen") && !path.contains("hanging")
        crossPlant = vanilla && Self.crossPlants.contains(path)
        landscape =
            ground || vanilla && Self.landscapeNames.contains(path)
            || tagged(["leaves", "logs", "flowers", "snow"])
    }

    package static func terrainSurface(_ state: BlockState, catalog: BlockCatalog?, guide: ResourceGuide? = nil) -> Bool? {
        guard !state.isOmitted else { return nil }
        if state.name == "minecraft:snow" {
            let value = state.properties["layers"] ?? catalog?.blocks[state.name]?.defaults["layers"]
            guard let value, let layers = Int(value), (1...8).contains(layers) else { return nil }
            return layers == 8
        }
        let traits = Self(state, guide: guide)
        let vanilla = state.name.hasPrefix("minecraft:")
        let path = ResourceIdentifier(state.name).path
        let tags = guide?.entry(state.name)?.tags(for: "block") ?? []
        if traits.ground || traits.ore || vanilla && (terrainNames.contains(path) || path.hasSuffix("_terracotta") && !path.contains("_glazed_"))
            || tags.contains(where: { ["minecraft:terracotta", "minecraft:ice", "minecraft:snow", "minecraft:nylium"].contains($0) })
        {
            return true
        }
        if state.isAir || traits.foliage || traits.wood { return false }
        return vanilla && catalog?.blocks[state.name] != nil ? false : nil
    }

    package static func terrainMaterial(_ state: BlockState, catalog: BlockCatalog? = nil, guide: ResourceGuide? = nil) -> Bool {
        state.name != "minecraft:bedrock" && terrainSurface(state, catalog: catalog, guide: guide) == true
    }

    package static func emitsLight(_ state: BlockState, catalog: BlockCatalog) throws -> Bool {
        guard isLight(ResourceIdentifier(state.name).path, vanilla: state.name.hasPrefix("minecraft:")), let definition = catalog.blocks[state.name]
        else { return false }
        if definition.properties["lit"] != nil || definition.defaults["lit"] != nil || state.properties["lit"] != nil {
            guard let lit = state.properties["lit"] ?? definition.defaults["lit"], ["false", "true"].contains(lit),
                definition.properties["lit"]?.contains(lit) == true
            else { throw WorldError.invalid("The active light state is unknown for \(state.name). Review its lit property") }
            return lit == "true"
        }
        if state.name == "minecraft:light" {
            guard let text = state.properties["level"] ?? definition.defaults["level"], let level = Int(text), (0...15).contains(level),
                definition.properties["level"]?.contains(text) == true
            else { throw WorldError.invalid("The active light state is unknown for \(state.name). Review its level property") }
            return level > 0
        }
        return true
    }

    private static func isLight(_ path: String, vanilla: Bool) -> Bool {
        vanilla && (Self.lights.contains(path) || path.hasSuffix("_candle") || path.hasSuffix("_candle_cake"))
    }

    package static let lights: Set<String> = [
        "torch", "wall_torch", "soul_torch", "soul_wall_torch", "lantern", "soul_lantern", "glowstone", "sea_lantern",
        "jack_o_lantern", "campfire", "soul_campfire", "redstone_lamp", "shroomlight", "beacon", "end_rod", "ochre_froglight", "verdant_froglight",
        "pearlescent_froglight", "light", "candle", "candle_cake", "redstone_torch", "redstone_wall_torch", "magma_block", "lava",
    ]
    private static let groundNames: Set<String> = [
        "stone", "deepslate", "granite", "diorite", "andesite", "tuff", "calcite", "dirt", "coarse_dirt", "rooted_dirt",
        "grass_block", "podzol", "mycelium", "mud", "clay", "sand", "red_sand", "gravel", "netherrack", "end_stone", "soul_sand", "soul_soil", "basalt",
        "blackstone",
    ]
    private static let landscapeNames: Set<String> = [
        "bedrock", "snow", "snow_block", "ice", "packed_ice", "blue_ice", "water", "lava", "short_grass",
        "tall_grass", "fern", "large_fern", "dead_bush", "seagrass", "tall_seagrass", "kelp", "kelp_plant", "vine", "glow_lichen",
    ]
    private static let terrainNames: Set<String> = [
        "bedrock", "snow", "snow_block", "powder_snow", "ice", "packed_ice", "blue_ice",
        "frosted_ice", "terracotta", "farmland", "dirt_path", "moss_block", "crimson_nylium", "warped_nylium", "dripstone_block", "smooth_basalt",
        "obsidian", "crying_obsidian", "magma_block", "amethyst_block", "budding_amethyst",
    ]
    private static let crops: Set<String> = [
        "wheat", "carrots", "potatoes", "beetroots", "nether_wart", "cocoa", "sweet_berry_bush", "melon_stem",
        "pumpkin_stem", "attached_melon_stem", "attached_pumpkin_stem", "torchflower_crop", "pitcher_crop",
    ]
    private static let plants: Set<String> = crops.union(crossPlants).union([
        "bush", "pink_petals", "wildflowers", "leaf_litter", "sunflower", "lilac", "rose_bush", "peony", "torchflower", "pitcher_plant", "glow_lichen",
        "hanging_roots", "lily_pad", "kelp", "kelp_plant",
        "moss_carpet", "pale_moss_carpet", "pale_hanging_moss", "weeping_vines", "weeping_vines_plant", "twisting_vines", "twisting_vines_plant",
        "cave_vines", "cave_vines_plant",
    ])
    private static let crossPlants: Set<String> = [
        "short_grass", "tall_grass", "fern", "large_fern", "seagrass", "tall_seagrass", "dead_bush", "dandelion",
        "poppy", "blue_orchid", "allium", "azure_bluet", "red_tulip", "orange_tulip", "white_tulip", "pink_tulip", "oxeye_daisy", "cornflower",
        "lily_of_the_valley", "brown_mushroom", "red_mushroom", "sugar_cane", "vine",
    ]
    private static let woodNames: Set<String> = ["ladder", "bamboo", "bamboo_block", "stripped_bamboo_block"]
    private static let woodPrefixes: Set<String> = [
        "oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry", "pale_oak", "bamboo", "crimson", "warped",
    ]
    private static let woodSuffixes: Set<String> = [
        "planks", "wood", "stairs", "slab", "fence", "fence_gate", "door", "trapdoor", "button", "pressure_plate", "sign", "hanging_sign", "mosaic",
    ]
}
