import Foundation
import Observation

@Observable @MainActor  package final class EditingMaterialModel {
    package init() {}

    package static let defaultIdentifier = "minecraft:stone"
    package var blockIdentifier = defaultIdentifier
    package var recentMaterials: [String] = []
    package var morphologyRadius = 1
    package var analysisSummary = ""
    package var usedMaterials: [String] = []
    package var replaceIdentifier = defaultIdentifier
    package var filterExpression = ""
    package var mixture = ""
    package var mixtureSeed = 1
    package var gradient = "Random"
    package var includeAir = true
}
