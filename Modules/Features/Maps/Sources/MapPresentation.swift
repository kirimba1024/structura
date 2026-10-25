import Meshing

package struct MapPresentation: Equatable {
    package let projection: MapProjection
    package let mode: MapMode
    package init(_ frame: MapFrame) {
        projection = frame.geometry?.projection ?? .top
        mode = frame.geometry?.mode ?? .surface
    }
}
