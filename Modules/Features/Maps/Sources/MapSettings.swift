import MapsCore
import Meshing

package struct MapSettings: Codable {
    package var radius = 8.0
    package var projection: OrthographicProjection = OrthographicProjection.top
    package var mode: MapMode = MapMode.surface
    package var creatures: CreatureMarkers = CreatureMarkers.auto
    package var colors = MapColorStyle()
    package var grid = false
    package var names: Bool?
    package init(
        radius: Double = 8.0, projection: OrthographicProjection = OrthographicProjection.top, mode: MapMode = MapMode.surface,
        creatures: CreatureMarkers = CreatureMarkers.auto, colors: MapColorStyle = MapColorStyle(), grid: Bool = false, names: Bool = true
    ) {
        self.radius = radius
        self.projection = projection
        self.mode = mode
        self.creatures = creatures
        self.colors = colors
        self.grid = grid
        self.names = names
    }
}
