import Document
import Formats
import Foundation
import Observation
import Voxel
import WorldModel

func selectionBlockPredicate(_ expression: String) throws -> BlockPredicate {
    let predicate = try BlockExpression.predicate(expression)
    guard !predicate.hasHeightLimit else {
        throw WorldError.invalid("The selection sets the area. Remove the previous height condition before continuing")
    }
    return predicate
}

struct MaterialEditInput: Equatable, Sendable {
    let identifier: String
    let filter: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identifier.utf8.elementsEqual(rhs.identifier.utf8) && lhs.filter.utf8.elementsEqual(rhs.filter.utf8)
    }

    func edit(
        in selection: BlockSelection, erase: Bool, manual: Bool = false, surface: SurfacePlacement.Surface? = nil,
        removeCreatures: Bool = false, removeItems: Bool = false
    ) throws -> RegionEdit {
        let choice: BlockPattern.Entry
        if erase {
            choice = .init(state: .air, retainsWater: manual)
        } else if manual {
            choice = try SurfacePlacement.choice(identifier, on: surface)
        } else {
            choice = try .init(state: BlockCatalog.resolve(identifier))
        }
        return try RegionEdit(
            selection: selection,
            state: choice.state,
            predicate: erase ? .any : selectionBlockPredicate(filter),
            pattern: manual ? BlockPattern(choice) : nil,
            removeCreatures: removeCreatures, removeItems: removeItems
        )
    }
}

package enum ReplaceMatchMode: String, CaseIterable, Sendable {
    case exactState = "Exact state"
    case allStates = "All states"
    case material = "Material"
}

package struct ReplacementInput: Equatable, Sendable {
    let material: MaterialEditInput
    let source: String
    let all: Bool
    let match: ReplaceMatchMode
    let clearInside: Bool?

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.material == rhs.material && lhs.source.utf8.elementsEqual(rhs.source.utf8) && lhs.all == rhs.all && lhs.match == rhs.match
            && lhs.clearInside == rhs.clearInside
    }
}

struct ReplacementContext: Equatable {
    let input: ReplacementInput
    let target: SelectionRequest
    let revision: UInt64
    let preview: UUID?
    let updatesPreview: Bool

}

package struct ReplacementFeedback {
    package enum State: Equatable {
        case preparing
        case accepted(String)
        case unchanged, cancelled
        case failure(String)
    }

    let id = UUID()
    let input: ReplacementInput
    let target: SelectionRequest
    var revision: UInt64
    package var state: State

    package var message: String {
        switch state {
        case .preparing: "Replacing selected blocks…"
        case .accepted(let summary): summary + " · Accepted in memory. Save writes the file."
        case .unchanged: "No blocks changed. Adjust From, To, conditions or the selected area, then Replace again."
        case .cancelled: "Replacement cancelled. No change was accepted."
        case .failure(let message): message
        }
    }

    package var isFailure: Bool {
        if case .failure = state { return true }
        return false
    }
}

@Observable @MainActor package final class EditingMaterialModel {
    package init() {}

    package static let defaultIdentifier = "minecraft:stone"
    package var blockIdentifier = defaultIdentifier
    package var recentMaterials: [String] = []
    package var replaceIdentifier = defaultIdentifier
    package var replaceAll = true
    package var replaceMatch = ReplaceMatchMode.allStates
    package var filterExpression = ""
    package let replacement = ReplacementMaterialModel()

    var editInput: MaterialEditInput {
        MaterialEditInput(
            identifier: blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines),
            filter: filterExpression)
    }
}

@Observable @MainActor package final class ReplacementMaterialModel {
    package init() {}
    package var blockIdentifier = EditingMaterialModel.defaultIdentifier
    package var filterExpression = ""
    package var clearInside = false

    var editInput: MaterialEditInput {
        MaterialEditInput(
            identifier: blockIdentifier.trimmingCharacters(in: .whitespacesAndNewlines),
            filter: filterExpression)
    }
}
