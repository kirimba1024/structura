import Assets
import Formats
import Foundation
import MapsCore
import Meshing
import WorldModel
import simd

package enum EntityProjections {
    package static func render(
        _ value: BlockClipboard, origin: BlockPosition, materials: MaterialLibrary, preservingPose: Bool = false, pixelLimit: Int? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> ProjectionSheet {
        let mesh = try SurfaceMesh.build(preservingPose ? value : try EntityTransform.aligned(value), materials: materials, check: check)
        return try render(mesh, origin: origin, materials: materials, pixelLimit: pixelLimit, check: check)
    }

    package static func render(
        _ mesh: SurfaceMesh, origin: BlockPosition, materials: MaterialLibrary, pixelLimit: Int? = nil, check: @Sendable () throws -> Void = {}
    ) throws -> ProjectionSheet {
        guard let extent = mesh.bounds else { throw WorldError.invalid("This entity has no visible model") }
        guard
            (0..<3).allSatisfy({
                extent.lower[$0].isFinite && extent.upper[$0].isFinite
                    && abs(extent.lower[$0]) <= Float(CoordinateLimits.horizontal.upperBound)
                    && abs(extent.upper[$0]) <= Float(CoordinateLimits.horizontal.upperBound)
            })
        else {
            throw WorldError.invalid("This entity has invalid projection bounds")
        }
        let lower = SIMD3(Int(floor(extent.lower.x)), Int(floor(extent.lower.y)), Int(floor(extent.lower.z)))
        let upper = SIMD3(Int(ceil(extent.upper.x)), Int(ceil(extent.upper.y)), Int(ceil(extent.upper.z)))
        let bounds = BlockSelection(
            BlockPosition(x: origin.x + lower.x, y: origin.y + lower.y, z: origin.z + lower.z),
            BlockPosition(x: origin.x + max(lower.x, upper.x - 1), y: origin.y + max(lower.y, upper.y - 1), z: origin.z + max(lower.z, upper.z - 1)))
        let density = max(1, min(32, 256 / max(bounds.dimensions.x, bounds.dimensions.y, bounds.dimensions.z)))
        if let pixelLimit {
            let size = bounds.dimensions
            let samples = 2 * (size.x * size.y + size.x * size.z + size.y * size.z) * density * density
            guard samples <= pixelLimit, mesh.faces.count <= SelectionModel.faceLimit else {
                throw WorldError.invalid("Entity views exceed the room pixel budget or geometry budget")
            }
        }
        let views = try SelectionProjections.order.map { projection in
            try check()
            let geometry = MapGeometry(bounds: bounds, projection: projection, mode: .surface, plane: 0)
            let image = try MapProjectionRaster.selection(mesh, materials: materials, geometry: geometry, origin: origin, pixelsPerBlock: density)
            var depths = [Int32](repeating: -1, count: geometry.width * geometry.height)
            for y in 0..<image.height {
                for x in 0..<image.width where image.pixels[(x + y * image.width) * 4 + 3] > 0 {
                    depths[x / density + (y / density) * geometry.width] = Int32(geometry.depth / 2)
                }
            }
            return ProjectionView(geometry: geometry, pixels: image.pixels, depths: depths, pixelsPerBlock: density)
        }
        return ProjectionSheet(views: views, groundY: nil, cavernRadius: nil, limitations: mesh.limitations)
    }
}
