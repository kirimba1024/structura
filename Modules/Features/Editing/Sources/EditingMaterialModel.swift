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

    func edit(in selection: BlockSelection,erase: Bool,paint: Bool = false,surface: SurfacePlacement.Surface? = nil) throws -> RegionEdit {
        try RegionEdit(
            selection: selection,
            state: erase ? .air : paint ? SurfacePlacement.state(identifier,on: surface) : BlockCatalog.resolve(identifier),
            predicate: BlockExpression.predicate(filter),
            pattern: erase ? nil : BlockExpression.pattern(mixture,seed: UInt64(bitPattern: Int64(seed)),gradient: BlockAxis(rawValue: gradient),
                resolve: { paint ? try SurfacePlacement.state($0) : try BlockCatalog.resolve($0) })
        )
    }
}

package enum ReplaceMatchMode: String,CaseIterable {
    case exactState = "Exact state",allStates = "All states",material = "Material"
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
    package var replaceMatch = ReplaceMatchMode.exactState
    package var filterExpression = ""
    package var mixture = ""
    package var mixtureSeed = 1
    package var gradient = "Random"

    var editInput: MaterialEditInput {
        MaterialEditInput(identifier: blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines),
            filter: filterExpression,mixture: mixture,seed: mixtureSeed,gradient: gradient)
    }
}
