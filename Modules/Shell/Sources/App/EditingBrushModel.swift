import Voxel
import Meshing
import WorldModel
import Foundation
import Observation

@Observable @MainActor final class EditingBrushModel {
    var pointerTool: PointerTool = .select
    var brushRadius = 0
    var brushSize: Int {
        get { brushRadius+1 }
        set { brushRadius = min(16,max(0,newValue-1)) }
    }
    var brushShape = BrushShape.sphere
    var brushAxis = BlockAxis.y
    var brushHeight = 1
    var planeY: Int?
    var brushOperation = BrushOperation.paint
    var terrainShape = BrushShape.disk
    var terrainAmount = 1
    var terrainTargetY = 64
    var terrainLevelMode = TerrainLevelMode.both
    var terrainFill = ""
    var moveWithTerrain = TerrainBrushSettings.defaultMoveWithTerrain
    var applyImmediately = false
    var eraseBlocks = true
    var eraseCreatures = false
    var eraseItems = false
    var strokeActive = false
    var extrudeDistance = 1
}
