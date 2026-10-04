import Foundation

enum LocalMapGeometry {
    static let span = Double(TerrainRange.blocks*2)

    static func surface(at position: SIMD3<Double>,height: WorldHeight,bounds: BlockSelection? = nil) -> MapGeometry {
        let center = SIMD3(Int(floor(position.x/16))*16+8,0,Int(floor(position.z/16))*16+8)
        var lower = BlockPosition(x: center.x-TerrainRange.blocks,y: height.minimum,z: center.z-TerrainRange.blocks)
        var upper = BlockPosition(x: center.x+TerrainRange.blocks-1,y: height.maximum-1,z: center.z+TerrainRange.blocks-1)
        if let bounds,bounds.lower.x <= upper.x,bounds.upper.x >= lower.x,bounds.lower.z <= upper.z,bounds.upper.z >= lower.z {
            lower = BlockPosition(x: max(lower.x,bounds.lower.x),y: lower.y,z: max(lower.z,bounds.lower.z))
            upper = BlockPosition(x: min(upper.x,bounds.upper.x),y: upper.y,z: min(upper.z,bounds.upper.z))
        }
        return MapGeometry(bounds: BlockSelection(lower,upper),projection: .top,mode: .surface,plane: 0)
    }
}
