package enum EntityDefaults {
    package static func health(_ identifier: String, dataVersion: Int) -> Float? {
        guard dataVersion == 3955 else { return nil }
        return healthByType[identifier]
    }

    private static let healthByType: [String: Float] = {
        let groups: [(Float, [String])] = [
            (1, ["magma_cube", "slime"]),
            (3, ["cod", "pufferfish", "rabbit", "salmon", "tropical_fish"]),
            (4, ["chicken", "snow_golem"]),
            (6, ["bat", "parrot", "tadpole"]),
            (8, ["endermite", "sheep", "silverfish", "wolf"]),
            (10, ["bee", "cat", "cow", "dolphin", "fox", "frog", "ghast", "glow_squid", "goat", "mooshroom", "ocelot", "pig", "squid"]),
            (12, ["armadillo", "cave_spider"]),
            (14, ["axolotl", "sniffer", "vex"]),
            (15, ["skeleton_horse", "zombie_horse"]),
            (16, ["bogged", "piglin", "spider"]),
            (
                20,
                [
                    "allay", "armor_stand", "blaze", "creeper", "drowned", "husk", "panda", "phantom", "skeleton", "stray", "strider", "villager",
                    "wandering_trader", "wither_skeleton", "zombie", "zombie_villager", "zombified_piglin",
                ]
            ),
            (24, ["evoker", "pillager", "vindicator"]),
            (26, ["witch"]),
            (30, ["breeze", "guardian", "polar_bear", "shulker", "turtle"]),
            (32, ["camel", "illusioner"]),
            (40, ["enderman", "hoglin", "zoglin"]),
            (50, ["piglin_brute"]),
            (53, ["donkey", "horse", "llama", "mule", "trader_llama"]),
            (80, ["elder_guardian"]),
            (100, ["giant", "iron_golem", "ravager"]),
            (200, ["ender_dragon"]),
            (300, ["wither"]),
            (500, ["warden"]),
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { health, names in names.map { ("minecraft:" + $0, health) } })
    }()
}
