import Foundation

package enum CreatureFamily: String, CaseIterable, Sendable {
    case all = "All entities"
    case hostile = "Hostile creatures"
    case passive = "Passive creatures"
    case neutral = "Neutral creatures"
    case items = "Dropped items"
    case specific = "Specific entity"

    package static func isCreature(_ identifier: String) -> Bool {
        identifier.hasPrefix("minecraft:")
            && (hostileTypes.contains(identifier.minecraftPath) || passiveTypes.contains(identifier.minecraftPath)
                || neutralTypes.contains(identifier.minecraftPath))
    }

    package func matches(_ identifier: String?, value: String) -> Bool {
        guard self != .all else { return true }
        guard let id = identifier else { return false }
        switch self {
        case .all: return true
        case .specific: return id == ResourceIdentifier(value.trimmingCharacters(in: .whitespacesAndNewlines)).identifier
        case .items: return id == "minecraft:item"
        case .hostile: return id.hasPrefix("minecraft:") && Self.hostileTypes.contains(id.minecraftPath)
        case .passive: return id.hasPrefix("minecraft:") && Self.passiveTypes.contains(id.minecraftPath)
        case .neutral: return id.hasPrefix("minecraft:") && Self.neutralTypes.contains(id.minecraftPath)
        }
    }

    private static let hostileTypes: Set<String> = [
        "blaze", "bogged", "breeze", "creaking", "creeper", "drowned", "elder_guardian", "endermite", "evoker",
        "ghast", "guardian", "hoglin", "husk", "magma_cube", "phantom", "piglin_brute", "pillager", "ravager", "shulker", "silverfish", "skeleton",
        "slime", "stray", "vex", "vindicator", "warden", "witch", "wither", "wither_skeleton", "zoglin", "zombie", "zombie_villager", "ender_dragon",
    ]
    private static let neutralTypes: Set<String> = [
        "bee", "cave_spider", "dolphin", "enderman", "fox", "goat", "iron_golem", "llama", "panda", "piglin",
        "polar_bear", "spider", "trader_llama", "wolf", "zombified_piglin",
    ]
    private static let passiveTypes: Set<String> = [
        "allay", "armadillo", "axolotl", "bat", "camel", "cat", "chicken", "cod", "cow", "donkey", "frog", "glow_squid",
        "horse", "mooshroom", "mule", "ocelot", "parrot", "pig", "pufferfish", "rabbit", "salmon", "sheep", "skeleton_horse", "sniffer", "snow_golem",
        "squid", "strider", "tadpole", "tropical_fish", "turtle", "villager", "wandering_trader",
    ]
}
