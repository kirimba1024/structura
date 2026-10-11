import Geometry
import WorldModel
package struct BrushCursor: Sendable {
    package let center: BlockPosition
    package let settings: BrushSettings
    package let erase: Bool
    package init(center: BlockPosition, settings: BrushSettings, erase: Bool) {
        self.center = center
        self.settings = settings
        self.erase = erase
    }
}
