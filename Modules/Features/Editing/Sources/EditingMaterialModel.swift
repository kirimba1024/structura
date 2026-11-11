import Formats
import Foundation
import Observation
import Voxel
import WorldModel

struct MaterialEditInput: Equatable, Sendable {
    let identifier: String
    let filter: String
    let mixture: String
    let seed: Int
    let gradient: String

    func edit(
        in selection: BlockSelection, erase: Bool, manual: Bool = false, surface: SurfacePlacement.Surface? = nil
    ) throws -> RegionEdit {
        let choice: BlockPattern.Entry
        if erase {
            choice = .init(state: .air, weight: 1, retainsWater: manual)
        } else if manual {
            choice = try SurfacePlacement.choice(identifier, on: surface)
        } else {
            choice = try .init(state: BlockCatalog.resolve(identifier), weight: 1)
        }
        let pattern =
            try erase ? nil : BlockExpression.pattern(mixture, seed: UInt64(bitPattern: Int64(seed)), gradient: BlockAxis(rawValue: gradient), manual: manual)
        return try RegionEdit(
            selection: selection,
            state: choice.state,
            predicate: erase ? .any : BlockExpression.predicate(filter),
            pattern: pattern ?? (manual ? BlockPattern(entries: [choice], seed: 0) : nil)
        )
    }
}

package enum ReplaceMatchMode: String, CaseIterable {
    case exactState = "Exact state"
    case allStates = "All states"
    case material = "Material"
}

@Observable @MainActor package final class EditingMaterialModel {
    package init() {}

    package static let defaultIdentifier = "minecraft:stone"
    package var blockIdentifier = defaultIdentifier
    package var recentMaterials: [String] = []
    package var morphologyRadius = 1
    package var replaceIdentifier = defaultIdentifier
    package var replaceAll = true
    package var replaceMatch = ReplaceMatchMode.allStates
    package var filterExpression = ""
    package var mixture = ""
    package var mixtureSeed = 1
    package var gradient = "Random"
    package let replacement = ReplacementMaterialModel()

    var editInput: MaterialEditInput {
        MaterialEditInput(
            identifier: blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines),
            filter: filterExpression, mixture: mixture, seed: mixtureSeed, gradient: gradient)
    }
}

@Observable @MainActor package final class ReplacementMaterialModel {
    package init() {}
    package var blockIdentifier = EditingMaterialModel.defaultIdentifier
    package var filterExpression = ""
    package var mixture = ""
    package var mixtureSeed = 1
    package var gradient = "Random"

    var editInput: MaterialEditInput {
        MaterialEditInput(
            identifier: blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines),
            filter: filterExpression, mixture: mixture, seed: mixtureSeed, gradient: gradient)
    }
}
