import Foundation
import Minecraft
import WorldModel

package enum EntityBounds {
    private static let sizes: [String: SIMD2<Double>] = [
        "allay": SIMD2(0.35, 0.6), "armadillo": SIMD2(0.7, 0.65), "armor_stand": SIMD2(0.5, 1.975), "arrow": SIMD2(0.5, 0.5),
        "axolotl": SIMD2(0.75, 0.42), "bat": SIMD2(0.5, 0.9), "bee": SIMD2(0.7, 0.6), "blaze": SIMD2(0.6, 1.8), "bogged": SIMD2(0.6, 1.99),
        "boat": SIMD2(1.375, 0.5625),
        "chest_boat": SIMD2(1.375, 0.5625), "breeze": SIMD2(0.6, 1.77), "camel": SIMD2(1.7, 2.375), "cat": SIMD2(0.6, 0.7),
        "cave_spider": SIMD2(0.7, 0.5), "chicken": SIMD2(0.4, 0.7), "cod": SIMD2(0.5, 0.3), "cow": SIMD2(0.9, 1.4), "creeper": SIMD2(0.6, 1.7),
        "dolphin": SIMD2(0.9, 0.6), "donkey": SIMD2(1.3964844, 1.5), "drowned": SIMD2(0.6, 1.95), "elder_guardian": SIMD2(1.9975, 1.9975),
        "end_crystal": SIMD2(2, 2), "ender_dragon": SIMD2(16, 8), "enderman": SIMD2(0.6, 2.9), "endermite": SIMD2(0.4, 0.3),
        "evoker": SIMD2(0.6, 1.95), "experience_orb": SIMD2(0.5, 0.5), "falling_block": SIMD2(0.98, 0.98), "fox": SIMD2(0.6, 0.7),
        "frog": SIMD2(0.5, 0.5), "ghast": SIMD2(4, 4), "giant": SIMD2(3.6, 12), "glow_squid": SIMD2(0.8, 0.8), "goat": SIMD2(0.9, 1.3),
        "guardian": SIMD2(0.85, 0.85), "hoglin": SIMD2(1.3964844, 1.4), "horse": SIMD2(1.3964844, 1.6), "husk": SIMD2(0.6, 1.95),
        "illusioner": SIMD2(0.6, 1.95), "iron_golem": SIMD2(1.4, 2.7), "item": SIMD2(0.25, 0.25), "llama": SIMD2(0.9, 1.87),
        "magma_cube": SIMD2(0.52, 0.52),
        "minecart": SIMD2(0.98, 0.7), "chest_minecart": SIMD2(0.98, 0.7), "furnace_minecart": SIMD2(0.98, 0.7), "hopper_minecart": SIMD2(0.98, 0.7),
        "tnt_minecart": SIMD2(0.98, 0.7), "spawner_minecart": SIMD2(0.98, 0.7), "command_block_minecart": SIMD2(0.98, 0.7),
        "mooshroom": SIMD2(0.9, 1.4), "mule": SIMD2(1.3964844, 1.6), "ocelot": SIMD2(0.6, 0.7), "panda": SIMD2(1.3, 1.25),
        "parrot": SIMD2(0.5, 0.9), "phantom": SIMD2(0.9, 0.5), "pig": SIMD2(0.9, 0.9), "piglin": SIMD2(0.6, 1.95), "piglin_brute": SIMD2(0.6, 1.95),
        "pillager": SIMD2(0.6, 1.95), "player": SIMD2(0.6, 1.8), "polar_bear": SIMD2(1.4, 1.4), "pufferfish": SIMD2(0.7, 0.7),
        "rabbit": SIMD2(0.4, 0.5), "ravager": SIMD2(1.95, 2.2), "salmon": SIMD2(0.7, 0.4), "sheep": SIMD2(0.9, 1.3), "shulker": SIMD2(1, 1),
        "silverfish": SIMD2(0.4, 0.3), "skeleton": SIMD2(0.6, 1.99), "skeleton_horse": SIMD2(1.3964844, 1.6), "sniffer": SIMD2(1.9, 1.75),
        "slime": SIMD2(0.52, 0.52),
        "snow_golem": SIMD2(0.7, 1.9), "spider": SIMD2(1.4, 0.9), "squid": SIMD2(0.8, 0.8), "stray": SIMD2(0.6, 1.99), "strider": SIMD2(0.9, 1.7),
        "tadpole": SIMD2(0.4, 0.3), "tnt": SIMD2(0.98, 0.98), "trader_llama": SIMD2(0.9, 1.87), "tropical_fish": SIMD2(0.5, 0.4),
        "turtle": SIMD2(1.2, 0.4), "vex": SIMD2(0.4, 0.8), "villager": SIMD2(0.6, 1.95), "vindicator": SIMD2(0.6, 1.95),
        "wandering_trader": SIMD2(0.6, 1.95), "warden": SIMD2(0.9, 2.9), "witch": SIMD2(0.6, 1.95), "wither": SIMD2(0.9, 3.5),
        "wither_skeleton": SIMD2(0.7, 2.4), "wolf": SIMD2(0.6, 0.85), "zoglin": SIMD2(1.3964844, 1.4), "zombie": SIMD2(0.6, 1.95),
        "zombie_horse": SIMD2(1.3964844, 1.6), "zombie_villager": SIMD2(0.6, 1.95), "zombified_piglin": SIMD2(0.6, 1.95),
        "leash_knot": SIMD2(0.375, 0.5), "block_display": SIMD2(1, 1), "item_display": SIMD2(0.5, 0.5), "text_display": SIMD2(1, 0.5),
    ]
    private static let ageable: Set<String> = [
        "armadillo", "axolotl", "bee", "camel", "cat", "chicken", "cow", "dolphin", "donkey", "drowned", "fox",
        "frog", "goat", "hoglin", "horse", "husk", "llama", "mooshroom", "mule", "ocelot", "panda", "pig", "piglin", "polar_bear", "rabbit", "sheep",
        "skeleton_horse", "sniffer", "squid", "glow_squid", "strider", "trader_llama", "turtle", "villager", "wolf", "zoglin", "zombie",
        "zombie_horse", "zombie_villager", "zombified_piglin",
    ]
    private static let eyes: [String: Float] = [
        "allay": 0.36, "armadillo": 0.26, "armor_stand": 1.7775, "axolotl": 0.2751, "bat": 0.45, "bee": 0.3, "blaze": 1.53, "bogged": 1.74, "breeze": 1.3452,
        "camel": 2.275, "cat": 0.35, "cave_spider": 0.45, "chicken": 0.644, "cod": 0.195, "cow": 1.3, "creeper": 1.445, "dolphin": 0.3, "donkey": 1.425,
        "drowned": 1.74, "elder_guardian": 0.99875, "enderman": 2.55, "endermite": 0.13, "evoker": 1.6575, "fox": 0.4, "frog": 0.425, "ghast": 2.6,
        "giant": 10.44, "glow_squid": 0.4, "goat": 1.105, "guardian": 0.425, "hoglin": 1.19, "horse": 1.52, "husk": 1.74, "illusioner": 1.6575,
        "iron_golem": 2.295, "llama": 1.7765, "magma_cube": 0.325, "mooshroom": 1.3, "mule": 1.52, "ocelot": 0.595, "panda": 1.0625, "parrot": 0.54,
        "phantom": 0.175, "pig": 0.765, "piglin": 1.79, "piglin_brute": 1.79, "pillager": 1.6575, "polar_bear": 1.19, "pufferfish": 0.455, "rabbit": 0.425,
        "ravager": 1.8700001, "salmon": 0.26, "sheep": 1.235, "shulker": 0.5, "silverfish": 0.13, "skeleton": 1.74, "skeleton_horse": 1.52, "slime": 0.325,
        "sniffer": 1.05, "snow_golem": 1.7, "spider": 0.65, "squid": 0.4, "stray": 1.74, "strider": 1.445, "tadpole": 0.19500001, "trader_llama": 1.7765,
        "tropical_fish": 0.26, "turtle": 0.34, "vex": 0.51875, "villager": 1.62, "vindicator": 1.6575, "wandering_trader": 1.62, "warden": 2.4650002,
        "witch": 1.62, "wither": 2.9750001, "wither_skeleton": 2.1, "wolf": 0.68, "zoglin": 1.19, "zombie": 1.74, "zombie_horse": 1.52,
        "zombie_villager": 1.74, "zombified_piglin": 1.79,
    ]
    private static let babyEyes: [String: Float] = [
        "armadillo": 0.156, "chicken": 0.2975, "cow": 0.665, "drowned": 0.93, "fox": 0.2975, "husk": 0.93, "mooshroom": 0.665, "piglin": 0.97,
        "turtle": 0.102000006, "zombie": 0.93, "zombie_villager": 0.93, "zombified_piglin": 0.97,
    ]
    private static let hanging: Set<String> = ["painting", "item_frame", "glow_item_frame"]
    private static let hidden: Set<String> = ["marker"]

    package static func slimeSize(_ data: NBT) -> Int {
        Int(min(127, max(1, (data["Size"]?.javaInt ?? 0) &+ 1)))
    }

    package static func phantomSize(_ data: NBT) -> Int { Int(min(64, max(0, data["Size"]?.javaInt ?? 0))) }

    package static func pufferState(_ data: NBT) -> Int {
        switch data["PuffState"]?.javaInt ?? 0 {
        case 0: 0
        case 1: 1
        default: 2
        }
    }

    private static func dimensionScale(_ kind: String, data: NBT) -> Double {
        switch kind {
        case "slime", "magma_cube": Double(slimeSize(data))
        case "phantom": Double(1 + Float(phantomSize(data)) * 0.15)
        case "pufferfish": [0.5, 0.7, 1][pufferState(data)]
        default: 1
        }
    }

    package static func box(_ entity: WorldEntity) -> (lower: SIMD3<Double>, upper: SIMD3<Double>)? {
        let kind = entity.id.minecraftPath
        let data = entity.data
        let p = entity.position
        guard !hidden.contains(kind) else { return nil }
        if entity.id == "minecraft:area_effect_cloud" {
            let value = data["Radius"]?.number ?? data["radius"]?.number ?? 3
            let radius = value.isFinite ? min(16, max(0.1, value)) : 3
            return (p - SIMD3(radius, 0, radius), p + SIMD3(radius, 0.9, radius))
        }
        if entity.id == "minecraft:lightning_bolt" { return (p - SIMD3(0.6, 0, 0.6), p + SIMD3(0.6, 24, 0.6)) }
        if kind == "item" { return (p - SIMD3(0.25, 0, 0.25), p + SIMD3(0.25, 0.5, 0.25)) }
        if hanging.contains(kind) { return (p - SIMD3(repeating: 0.5), p + SIMD3(repeating: 0.5)) }
        var size = sizes[kind] ?? SIMD2(0.6, 1.8)
        if kind == "interaction", let width = data["width"]?.number, let height = data["height"]?.number, width.isFinite, height.isFinite {
            size = SIMD2(min(64, max(0.1, width)), min(64, max(0.1, height)))
        }
        size *= dimensionScale(kind, data: data)
        if kind == "armor_stand", (data["Small"]?.integer ?? 0) != 0 { size *= 0.5 }
        if kind == "camel", (data["LastPoseTick"]?.integer ?? 0) < 0 { size.y -= 1.43 }
        if isBaby(data, identifier: entity.id) { size *= kind == "camel" ? 0.45 : 0.5 }
        let half = size.x / 2
        return (SIMD3(p.x - half, p.y, p.z - half), SIMD3(p.x + half, p.y + size.y, p.z + half))
    }

    package static func standingEyeHeight(_ entity: WorldEntity) -> Float? {
        let kind = entity.id.minecraftPath
        let data = entity.data
        guard let base = eyes[kind] else { return nil }
        let eye = base * Float(dimensionScale(kind, data: data))
        return isBaby(data, identifier: entity.id) ? babyEyes[kind] ?? eye * (kind == "camel" ? 0.45 : 0.5) : eye
    }

    package static func isBaby(_ data: NBT, identifier: String) -> Bool {
        guard identifier.hasPrefix("minecraft:"), ageable.contains(identifier.minecraftPath) else { return false }
        return (data["IsBaby"]?.number ?? data["is_baby"]?.number ?? 0) != 0 || (data["Age"]?.number ?? data["age"]?.number ?? 0) < 0
    }
}
