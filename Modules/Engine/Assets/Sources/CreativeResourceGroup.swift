import Minecraft
import Foundation

package enum CreativeResourceGroup: String,CaseIterable,Sendable {
    case building = "Building Blocks",colored = "Colored Blocks",natural = "Natural Blocks"
    case functional = "Functional Blocks",redstone = "Redstone Blocks"
    case tools = "Tools & Utilities",combat = "Combat",food = "Food & Drinks",ingredients = "Ingredients",spawnEggs = "Spawn Eggs",creatures = "Creatures"
    case effects = "Effects",other = "Other resources",technical = "Operator Utilities"

    private static let catalog = try? CreativeCatalog.bundled(version: MinecraftClient.preferredVersion)

    package var icon: String {
        if let tab = Self.catalog?.tabs.first(where: { $0.name == rawValue }) { return tab.icon }
        switch self {
        case .creatures: return "minecraft:cow"
        case .effects: return "minecraft:strength"
        default: return "minecraft:chest"
        }
    }

    package static func groups(_ entry: ResourceGuide.Entry) -> Set<Self> {
        var result = Set((catalog?.tabs ?? []).filter { $0.entries.contains(entry.id) }.compactMap { Self(rawValue: $0.name) })
        if entry.kinds.contains("entity") { result.insert(.creatures) }
        if entry.kinds.contains("effect") { result.insert(.effects) }
        return result.isEmpty ? [.other] : result
    }
}
