import Voxel
import Meshing
import Minecraft
import Foundation

package enum IndividualEntityGroup: String,CaseIterable,Sendable {
    case all = "All entities",creatures = "Creatures",vehicles = "Vehicles",decorations = "Decorations"
    case projectiles = "Projectiles",displays = "Displays",technical = "Technical & effects",other = "Other"

    package func matches(_ identifier: String) -> Bool { self == .all || self == Self.group(identifier) }

    package static func group(_ identifier: String) -> Self {
        guard identifier.hasPrefix("minecraft:") else { return .other }
        let path = identifier.minecraftPath
        if path == "boat" || path == "chest_boat" || path.hasSuffix("_boat") || path.hasSuffix("_raft") || path.hasSuffix("minecart") { return .vehicles }
        if ["armor_stand","painting","item_frame","glow_item_frame","leash_knot","mannequin"].contains(path) { return .decorations }
        if ["block_display","item_display","text_display"].contains(path) { return .displays }
        if ["arrow","spectral_arrow","trident","snowball","egg","ender_pearl","eye_of_ender","fireball","small_fireball","dragon_fireball","wither_skull","shulker_bullet","firework_rocket","potion","splash_potion","lingering_potion","experience_bottle","wind_charge","breeze_wind_charge","fishing_bobber"].contains(path) { return .projectiles }
        if ["marker","interaction","area_effect_cloud","experience_orb","evoker_fangs","lightning_bolt","tnt","falling_block","end_crystal","ominous_item_spawner"].contains(path) { return .technical }
        if CreatureFamily.isCreature(identifier) { return .creatures }
        return .other
    }
}
