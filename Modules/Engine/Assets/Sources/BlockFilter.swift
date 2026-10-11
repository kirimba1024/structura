import Minecraft
import Formats
import WorldModel
import Foundation

package enum BlockFamily: String, CaseIterable, Sendable {
    case all = "All blocks", ores = "Ores", foliage = "Foliage", fluids = "Fluids"
    case containers = "Containers", specific = "Specific block", tag = "Block tag"
}

package struct BlockFilter: Hashable, Sendable {
    package var family: BlockFamily = .all
    package var value = ""

    package var isActive: Bool { family != .all }
    package var title: String { (family == .specific || family == .tag) && !value.isEmpty ? value : family.rawValue }

    package func matches(_ state: BlockState,guide: ResourceGuide?) -> Bool {
        guard !state.isAir,!state.isOmitted else { return false }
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
        case .containers: return BlockEntityType.isContainer(state)
        }
    }
    package init(family: BlockFamily = .all, value: String = "") {
        self.family = family
        self.value = value
    }

}

