import Voxel
import WorldModel

package struct BrushCursor: Sendable {
    package enum Terrain: Sendable {
        case footprint
        case forecast(TerrainHeightOutline)
    }

    package let center: BlockPosition
    package let settings: BrushSettings
    package let erase: Bool
    package let terrain: Terrain?
    package init(center: BlockPosition, settings: BrushSettings, erase: Bool, terrain: Terrain? = nil) {
        self.center = center
        self.settings = settings
        self.erase = erase
        self.terrain = terrain
    }
}
