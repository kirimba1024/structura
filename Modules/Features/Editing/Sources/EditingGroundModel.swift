import Foundation
import Observation
import Voxel

package enum GroundCleanupOperation: String, CaseIterable, Sendable {
    case ground = "Remove ground"
    case foliage = "Remove foliage"
    case largestPart = "Keep largest part"
    case smallParts = "Remove small parts"
    case blockCleanup = "Clean up selected blocks"
    case clipboardCleanup = "Copy with block cleanup"
}

@Observable @MainActor package final class EditingGroundModel {
    package init() {}

    package var cleanupOperation = GroundCleanupOperation.ground
    package var groundWallThickness = 1
    package var groundKeep = ""
    package var groundRemove = ""
    package var keepCrops = true
}

package enum StructureShapeOperation: String, CaseIterable, Sendable {
    case expand = "Expand"
    case shrink = "Shrink"
}

@Observable @MainActor package final class EditingShapeModel {
    package init() {}
    package var operation = StructureShapeOperation.expand { didSet { noChange = nil } }
    package var radius = 1 { didSet { noChange = nil } }
    package var material = "minecraft:stone" { didSet { noChange = nil } }
    var noChange: (targetVersion: UInt64, revision: UInt64, virtualID: UUID?, message: String)?
}

package enum MaterialLayerOperation: String, CaseIterable, Sendable {
    case replace = "Replace"
    case erase = "Erase"
}

@Observable @MainActor package final class EditingLayerModel {
    package init() {}
    package var operation = MaterialLayerOperation.replace
    package var minimum = 0
    package var maximum = 64
    package var filter = "dirt | grass_block | sand | gravel"
    package var replacement = "minecraft:stone"
}

@Observable @MainActor package final class EditingSpaceModel {
    package init() {}
    package var mode = PlacementSpace.envelope
}
