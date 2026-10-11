import Meshing
import Assets
import WorldModel
import Foundation

package enum LocalMapGeometry {
    package static let span = Double(TerrainRange.blocks*2)

    package static func surface(at position: SIMD3<Double>,height: WorldHeight,bounds: BlockSelection? = nil) -> MapGeometry {
        let center = SIMD3(Int(floor(position.x/16))*16+8,0,Int(floor(position.z/16))*16+8)
        var lower = BlockPosition(x: center.x-TerrainRange.blocks,y: height.minimum,z: center.z-TerrainRange.blocks)
        var upper = BlockPosition(x: center.x+TerrainRange.blocks-1,y: height.maximum-1,z: center.z+TerrainRange.blocks-1)
        if let bounds,bounds.lower.x <= upper.x,bounds.upper.x >= lower.x,bounds.lower.z <= upper.z,bounds.upper.z >= lower.z {
            lower = BlockPosition(x: max(lower.x,bounds.lower.x),y: lower.y,z: max(lower.z,bounds.lower.z))
            upper = BlockPosition(x: min(upper.x,bounds.upper.x),y: upper.y,z: min(upper.z,bounds.upper.z))
        }
        return MapGeometry(bounds: BlockSelection(lower,upper),projection: .top,mode: .surface,plane: 0)
    }

    package static func plane(at position: SIMD3<Double>,height: WorldHeight,projection: MapProjection,projects: Bool = false,plane fixedPlane: Int? = nil) -> MapGeometry {
        let axis = projection.horizontalAxis,depth = projection.depthAxis
        let horizontal = floorDiv(Int(floor(position[axis])),16)*16+8
        let plane = fixedPlane ?? Int(floor(position[depth]))
        let centerDepth = floorDiv(Int(floor(position[depth])),16)*16+8
        var lower = SIMD3<Int>.zero,upper = SIMD3<Int>.zero
        let half = TerrainRange.blocks
        lower[axis] = horizontal-half
        upper[axis] = horizontal+half-1
        lower.y = height.minimum; upper.y = height.maximum-1
        lower[depth] = projects ? centerDepth-TerrainRange.blocks : plane
        upper[depth] = projects ? centerDepth+TerrainRange.blocks-1 : plane
        return MapGeometry(bounds: BlockSelection(
            BlockPosition(x: lower.x,y: lower.y,z: lower.z),BlockPosition(x: upper.x,y: upper.y,z: upper.z)),
            projection: projection,mode: projects ? .projection : .slice,plane: plane,step: max(1,(height.height*2+32+1023)/1024),startsAtPlane: projects)
    }

    package static func expanded(at position: SIMD3<Double>,height: WorldHeight,bounds: BlockSelection?,projection: MapProjection,mode: MapMode,plane: Int?,fixedPlane: Int?,filter: BlockFilter) -> MapGeometry? {
        var geometry: MapGeometry
        if projection.depthAxis != 1,mode == .slice || mode == .projection {
            geometry = Self.plane(at: position,height: height,projection: projection,projects: mode == .projection,plane: fixedPlane)
        } else if mode == .surface || filter.isActive {
            geometry = Self.surface(at: position,height: height,bounds: bounds)
            if filter.isActive {
                geometry = MapGeometry(bounds: geometry.bounds,projection: projection,mode: mode,plane: plane ?? Int(floor(position[projection.depthAxis])))
            }
        } else { return nil }
        geometry.filter = filter
        return geometry
    }
}
