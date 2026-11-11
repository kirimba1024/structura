import MapsCore
import Meshing

package struct MapPresentation: Equatable {
    package let projection: OrthographicProjection
    package let mode: MapMode
    package init(_ frame: MapFrame) {
        projection = frame.geometry?.projection ?? .top
        mode = frame.geometry?.mode ?? .surface
    }
}
