import Foundation
import Observation
import Voxel

package enum GroundCleanupOperation: String, CaseIterable, Sendable {
    case ground = "Remove ground"
    case foliage = "Remove foliage"
    case replaceLayer = "Replace layer"
    case eraseLayer = "Erase layer"
    case largestPart = "Keep largest part"
    case smallParts = "Remove small parts"
    case blockCleanup = "Clean up selected blocks"
    case clipboardCleanup = "Copy with block cleanup"
    case protectedSpace = "Copy protected space"
    case expand = "Expand shape"
    case shrink = "Shrink shape"
}

@Observable @MainActor package final class EditingGroundModel {
    package init() {}

    package var cleanupOperation = GroundCleanupOperation.ground
    package var protectedSpace = PlacementSpace.envelope
    package var morphologyRadius = 1
    package var shapeMaterial = "minecraft:stone"
    package var groundWallThickness = 1
    package var groundKeep = ""
    package var groundRemove = ""
    package var layerMinimum = 0
    package var layerMaximum = 64
    package var layerFilter = "dirt | grass_block | sand | gravel"
    package var layerReplacement = "minecraft:stone"
    package var keepCrops = true
}
