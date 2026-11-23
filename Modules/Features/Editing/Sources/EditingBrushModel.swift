import Foundation
import Meshing
import Observation
import Voxel
import WorldModel

@Observable @MainActor package final class EditingBrushModel {
    package let applyMode: EditingApplyMode
    package init(applyMode: EditingApplyMode = EditingApplyMode()) { self.applyMode = applyMode }

    package internal(set) var pointerTool: PointerTool = .select
    private var width = 1
    package var brushRadius: Int {
        get { width / 2 }
        set { brushWidth = min(16, max(0, newValue)) * 2 + 1 }
    }
    package var brushWidth: Int {
        get { width }
        set { width = min(BrushSettings.widthRange.upperBound, max(BrushSettings.widthRange.lowerBound, newValue)) }
    }
    package var brushShape = BrushShape.sphere
    package var brushAxis = BlockAxis.y
    package var brushHeight = 1
    package var planeY: Int?
    package var placeBlocks = true
    package var brushOperation = BrushOperation.paint
    package var lastTerrainOperation = BrushOperation.raise
    package var terrainShape = BrushShape.disk
    package var terrainAmount = 1
    package var terrainTargetY = 64
    package var terrainLevelMode = TerrainLevelMode.both
    package var terrainFill = ""
    package var moveWithTerrain = TerrainBrushSettings.defaultMoveWithTerrain
    package var applyImmediately: Bool {
        get { applyMode.immediate }
        set { applyMode.immediate = newValue }
    }
    package var eraseBlocks = true
    package var eraseCreatures = false
    package var eraseItems = false
    package var strokeActive = false
    package var extrudeDirection = BlockDirection.up
    package var extrudeDistance = 1
    package var extrudeAxis: BlockAxis {
        switch extrudeDirection {
        case .east, .west: .x
        case .up, .down: .y
        case .north, .south: .z
        }
    }
}
