import Foundation
import Observation

@Observable @MainActor final class EditingMaterialModel {
    static let defaultIdentifier = "minecraft:stone"
    var blockIdentifier = defaultIdentifier
    var recentMaterials: [String] = []
    var morphologyRadius = 1
    var analysisSummary = ""
    var usedMaterials: [String] = []
    var replaceIdentifier = defaultIdentifier
    var filterExpression = ""
    var mixture = ""
    var mixtureSeed = 1
    var gradient = "Random"
    var includeAir = true
}
