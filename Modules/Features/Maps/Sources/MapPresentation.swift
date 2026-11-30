import CoreGraphics
import MapsCore
import Meshing
import RenderStyle

package struct MapPresentation: Equatable {
    package let projection: OrthographicProjection
    package let mode: MapMode
    package init(_ frame: MapFrame) {
        projection = frame.geometry?.projection ?? .top
        mode = frame.geometry?.mode ?? .surface
    }

    package static func backgroundShade(for projection: OrthographicProjection) -> Float {
        projection.depthAxis == 1 ? RenderMapUnknownShade : RenderMapEmptyShade
    }

    package static func rasterRect(for frame: MapFrame, in region: MapViewRegion, size: CGSize) -> CGRect {
        let source = frame.region
        let center = region.coordinates(source.center)
        let width = source.span / region.span * size.width
        let height = source.height / region.height * size.height
        return CGRect(x: center.x * size.width - width / 2, y: center.y * size.height - height / 2, width: width, height: height)
    }
}
