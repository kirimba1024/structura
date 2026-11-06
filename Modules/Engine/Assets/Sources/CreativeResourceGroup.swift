import Foundation
import Minecraft

package enum CreativeResourceGroup: String, CaseIterable, Sendable {
    case building = "Building Blocks"
    case colored = "Colored Blocks"
    case natural = "Natural Blocks"
    case functional = "Functional Blocks"
    case redstone = "Redstone Blocks"
    case tools = "Tools & Utilities"
    case combat = "Combat"
    case food = "Food & Drinks"
    case ingredients = "Ingredients"
    case spawnEggs = "Spawn Eggs"
    case creatures = "Creatures"
    case effects = "Status effects"
    case other = "Other resources"
    case technical = "Operator Utilities"
    case vehicles = "Vehicles"
    case decorations = "Decorations"
    case projectiles = "Projectiles"
    case displays = "Displays"
    case worldEffects = "World effects"
    case technicalEntities = "Technical entities"
    case otherEntities = "Other entities"

    private static let catalog = try? CreativeCatalog.bundled(version: MinecraftClient.preferredVersion)

    package var icon: String {
        if let tab = Self.catalog?.tabs.first(where: { $0.name == rawValue }) { return tab.icon }
        switch self {
        case .creatures: return "minecraft:cow"
        case .effects: return "minecraft:strength"
        case .vehicles: return "minecraft:oak_boat"
        case .decorations: return "minecraft:item_frame"
        case .projectiles: return "minecraft:arrow"
        case .displays: return "minecraft:command_block"
        case .worldEffects: return "minecraft:firework_rocket"
        case .technicalEntities: return "minecraft:structure_void"
        case .otherEntities: return "minecraft:barrier"
        default: return "minecraft:chest"
        }
    }

    package static func groups(_ entry: ResourceGuide.Entry) -> Set<Self> {
        let identifier = entry.kinds.contains("block") ? catalog?.blockItems?[entry.id] ?? entry.id : entry.id
        var result = Set(
            (catalog?.tabs ?? []).filter { !entry.kinds.isDisjoint(with: ["block", "item"]) && $0.entries.contains(identifier) }.compactMap {
                Self(rawValue: $0.name)
            })
        if entry.kinds.contains("entity"), let group = Self(rawValue: EntityCatalogGroup.group(entry.id).rawValue) { result.insert(group) }
        if entry.kinds.contains("effect") { result.insert(.effects) }
        return result.isEmpty ? [.other] : result
    }
}
