import Foundation

enum MapBlockFamily: String, CaseIterable, Sendable {
    case all = "All blocks", ores = "Ores", foliage = "Foliage", fluids = "Fluids"
    case containers = "Containers", specific = "Specific block", tag = "Block tag"
}

struct MapBlockFilter: Hashable, Sendable {
    var family = MapBlockFamily.all
    var value = ""

    var isActive: Bool { family != .all }
    var title: String { (family == .specific || family == .tag) && !value.isEmpty ? value : family.rawValue }

    func matches(_ state: BlockState,guide: ResourceGuide?) -> Bool {
        guard !state.isAir,!state.isOmitted else { return false }
        let path = ResourceIdentifier(state.name).path
        let tags = guide?.entry(state.name)?.tags ?? []
        switch family {
        case .all: return true
        case .specific:
            guard let wanted = try? BlockState(identifier: value.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
            return state.name == wanted.name && wanted.properties.allSatisfy { state.properties[$0.key] == $0.value }
        case .tag:
            let tag = value.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            return !tag.isEmpty && tags.contains(ResourceIdentifier(tag).identifier)
        case .ores: return BlockTraits(state,guide: guide).ore
        case .foliage: return BlockTraits(state,guide: guide).foliage
        case .fluids: return state.name == "minecraft:water" || state.name == "minecraft:lava"
        case .containers: return Self.containers.contains(path) || path.hasSuffix("_shulker_box")
        }
    }

    private static let containers: Set<String> = ["chest","trapped_chest","barrel","hopper","dispenser","dropper","furnace","blast_furnace","smoker",
        "brewing_stand","crafter","shulker_box"]
}

enum MapCreatureFamily: String, CaseIterable, Sendable {
    case all = "All entities", hostile = "Hostile creatures", passive = "Passive creatures"
    case neutral = "Neutral creatures", items = "Dropped items", specific = "Specific entity"

    static func isCreature(_ identifier: String) -> Bool {
        identifier.hasPrefix("minecraft:") && (hostileTypes.contains(identifier.minecraftPath) || passiveTypes.contains(identifier.minecraftPath) || neutralTypes.contains(identifier.minecraftPath))
    }

    func matches(_ entity: MapEntity,value: String) -> Bool {
        guard self != .all else { return true }
        guard let id = entity.entity?.id else { return false }
        switch self {
        case .all: return true
        case .specific: return id == ResourceIdentifier(value.trimmingCharacters(in: .whitespacesAndNewlines)).identifier
        case .items: return id == "minecraft:item"
        case .hostile: return id.hasPrefix("minecraft:") && Self.hostileTypes.contains(id.minecraftPath)
        case .passive: return id.hasPrefix("minecraft:") && Self.passiveTypes.contains(id.minecraftPath)
        case .neutral: return id.hasPrefix("minecraft:") && Self.neutralTypes.contains(id.minecraftPath)
        }
    }

    private static let hostileTypes: Set<String> = ["blaze","bogged","breeze","creaking","creeper","drowned","elder_guardian","endermite","evoker",
        "ghast","guardian","hoglin","husk","magma_cube","phantom","piglin_brute","pillager","ravager","shulker","silverfish","skeleton",
        "slime","stray","vex","vindicator","warden","witch","wither","wither_skeleton","zoglin","zombie","zombie_villager","ender_dragon"]
    private static let neutralTypes: Set<String> = ["bee","cave_spider","dolphin","enderman","fox","goat","iron_golem","llama","panda","piglin",
        "polar_bear","spider","trader_llama","wolf","zombified_piglin"]
    private static let passiveTypes: Set<String> = ["allay","armadillo","axolotl","bat","camel","cat","chicken","cod","cow","donkey","frog","glow_squid",
        "horse","mooshroom","mule","ocelot","parrot","pig","pufferfish","rabbit","salmon","sheep","skeleton_horse","sniffer","snow_golem",
        "squid","strider","tadpole","tropical_fish","turtle","villager","wandering_trader"]
}
