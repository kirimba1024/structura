import Voxel
import Meshing
import WorldModel
import Foundation
import Observation

@Observable @MainActor  package final class EditingBrushModel {
    package init() {}

    package var pointerTool: PointerTool = .select
    package var brushRadius = 0
    package var brushSize: Int {
        get { brushRadius+1 }
        set { brushRadius = min(16,max(0,newValue-1)) }
    }
    package var brushShape = BrushShape.sphere
    package var brushAxis = BlockAxis.y
    package var brushHeight = 1
    package var planeY: Int?
    package var placeBlocks = false
    package var brushOperation = BrushOperation.paint
    package var lastTerrainOperation = BrushOperation.raise
    package var terrainShape = BrushShape.disk
    package var terrainAmount = 1
    package var terrainTargetY = 64
    package var terrainLevelMode = TerrainLevelMode.both
    package var terrainFill = ""
    package var moveWithTerrain = TerrainBrushSettings.defaultMoveWithTerrain
    package var applyImmediately = false
    package var eraseBlocks = true
    package var eraseCreatures = false
    package var eraseItems = false
    package var strokeActive = false
    package var extrudeDistance = 1
}
