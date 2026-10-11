import Foundation
import Observation

@Observable @MainActor  package final class EditingGroundModel {
    package init() {}

    package var groundWallThickness = 1
    package var groundKeep = ""
    package var groundRemove = ""
    package var layerMinimum = 0
    package var layerMaximum = 64
    package var layerFilter = "dirt | grass_block | sand | gravel"
    package var layerReplacement = "minecraft:stone"
    package var keepCrops = true
}
