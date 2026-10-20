import Foundation
import Observation
import Formats
import Voxel
import WorldModel

struct MaterialEditInput: Equatable, Sendable {
    let identifier: String
    let filter: String
    let mixture: String
    let seed: Int
    let gradient: String

    func edit(in selection: BlockSelection,erase: Bool,surface: SurfacePlacement.Surface? = nil) throws -> RegionEdit {
        try RegionEdit(
            selection: selection,
            state: erase ? .air : surface.map { try SurfacePlacement.state(identifier,on: $0) } ?? BlockCatalog.resolve(identifier),
            predicate: BlockExpression.predicate(filter),
            pattern: erase ? nil : BlockExpression.pattern(mixture,seed: UInt64(bitPattern: Int64(seed)),gradient: BlockAxis(rawValue: gradient))
        )
    }
}

package enum ReplaceMatchMode: String,CaseIterable {
    case allStates = "All states",exactState = "Exact state"
}

@Observable @MainActor  package final class EditingMaterialModel {
    package init() {}

    package static let defaultIdentifier = "minecraft:stone"
    package var blockIdentifier = defaultIdentifier
    package var recentMaterials: [String] = []
    package var morphologyRadius = 1
    package var analysisSummary = ""
    package var usedMaterials: [String] = []
    package var replaceIdentifier = defaultIdentifier
    package var replaceMatch = ReplaceMatchMode.allStates
    package var filterExpression = ""
    package var mixture = ""
    package var mixtureSeed = 1
    package var gradient = "Random"
    package var includeAir = true

    var editInput: MaterialEditInput {
        MaterialEditInput(identifier: blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines),
            filter: filterExpression,mixture: mixture,seed: mixtureSeed,gradient: gradient)
    }
}
