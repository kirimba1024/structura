import Foundation

package enum EntityCatalogGroup: String, CaseIterable, Sendable {
    case all = "All entities"
    case creatures = "Creatures"
    case vehicles = "Vehicles"
    case decorations = "Decorations"
    case projectiles = "Projectiles"
    case displays = "Displays"
    case worldEffects = "World effects"
    case technical = "Technical entities"
    case other = "Other entities"

    package var identifier: String {
        switch self {
        case .all: "all"
        case .creatures: "creatures"
        case .vehicles: "vehicles"
        case .decorations: "decorations"
        case .projectiles: "projectiles"
        case .displays: "displays"
        case .worldEffects: "world_effects"
        case .technical: "technical"
        case .other: "other"
        }
    }

    package func matches(_ identifier: String) -> Bool { self == .all || self == Self.group(identifier) }
    package static func isWorldEffect(_ identifier: String) -> Bool {
        ["minecraft:area_effect_cloud", "minecraft:lightning_bolt", "minecraft:firework_rocket"].contains(identifier)
    }

    package static func group(_ identifier: String) -> Self {
        guard identifier.hasPrefix("minecraft:") else { return .other }
        let path = identifier.minecraftPath
        if isWorldEffect(identifier) { return .worldEffects }
        if path == "boat" || path == "chest_boat" || path.hasSuffix("_boat") || path.hasSuffix("_raft") || path.hasSuffix("minecart") { return .vehicles }
        if ["armor_stand", "painting", "item_frame", "glow_item_frame", "leash_knot", "mannequin"].contains(path) { return .decorations }
        if ["block_display", "item_display", "text_display"].contains(path) { return .displays }
        if [
            "arrow", "spectral_arrow", "trident", "snowball", "egg", "ender_pearl", "eye_of_ender", "fireball", "small_fireball", "dragon_fireball",
            "wither_skull", "shulker_bullet", "potion", "splash_potion", "lingering_potion", "experience_bottle", "wind_charge", "breeze_wind_charge",
            "fishing_bobber",
        ].contains(path) {
            return .projectiles
        }
        if ["marker", "interaction", "experience_orb", "evoker_fangs", "tnt", "falling_block", "end_crystal", "ominous_item_spawner"].contains(path) {
            return .technical
        }
        return CreatureFamily.isCreature(identifier) ? .creatures : .other
    }
}
