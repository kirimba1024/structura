import Foundation
import Observation

@Observable @MainActor final class EditingGroundModel {
    var groundWallThickness = 1
    var groundKeep = ""
    var groundRemove = ""
    var layerMinimum = 0
    var layerMaximum = 64
    var layerFilter = "dirt | grass_block | sand | gravel"
    var layerReplacement = "minecraft:stone"
    var keepCrops = true
}
