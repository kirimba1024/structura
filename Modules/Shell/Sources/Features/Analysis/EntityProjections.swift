import Meshing
import MapsCore
import Formats
import Assets
import WorldModel
import Foundation
import simd

package enum EntityProjections {
    package static func render(_ value: BlockClipboard,origin: BlockPosition,materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> ProjectionSheet {
        let mesh = try SurfaceMesh.build(try EntityTransform.aligned(value),materials: materials,check: check)
        return try render(mesh,origin: origin,materials: materials,check: check)
    }

    package static func render(_ mesh: SurfaceMesh,origin: BlockPosition,materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> ProjectionSheet {
        guard let extent = mesh.bounds else { throw WorldError.invalid("This entity has no visible model") }
        let lower = SIMD3(Int(floor(extent.lower.x)),Int(floor(extent.lower.y)),Int(floor(extent.lower.z)))
        let upper = SIMD3(Int(ceil(extent.upper.x)),Int(ceil(extent.upper.y)),Int(ceil(extent.upper.z)))
        let bounds = BlockSelection(
            BlockPosition(x: origin.x+lower.x,y: origin.y+lower.y,z: origin.z+lower.z),
            BlockPosition(x: origin.x+max(lower.x,upper.x-1),y: origin.y+max(lower.y,upper.y-1),z: origin.z+max(lower.z,upper.z-1)))
        let density = max(1,min(32,256/max(bounds.dimensions.x,bounds.dimensions.y,bounds.dimensions.z)))
        let views = try SelectionProjections.order.map { projection in
            try check()
            let geometry = MapGeometry(bounds: bounds,projection: projection,mode: .surface,plane: 0)
            let image = try OrthographicRaster.selection(mesh,materials: materials,geometry: geometry,origin: origin,pixelsPerBlock: density)
            var depths = [Int32](repeating: -1,count: geometry.width*geometry.height)
            for y in 0..<image.height { for x in 0..<image.width where image.pixels[(x+y*image.width)*4+3] > 0 {
                depths[x/density+(y/density)*geometry.width] = Int32(geometry.depth/2)
            } }
            return ProjectionView(geometry: geometry,pixels: image.pixels,depths: depths,pixelsPerBlock: density)
        }
        return ProjectionSheet(views: views,groundY: nil,cavernRadius: nil)
    }
}
