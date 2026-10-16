import Voxel
import Meshing
import WorldModel
import Foundation

package struct GuideLines: Equatable, Sendable {
    package static let reach = 8
    package static let rows = 3
    package let chunks: Bool
    package let sections: Bool
    package let height: ClosedRange<Int>
    package let buildPlane: BlockSelection?
    package let planeY: Int?

    package func vertices(camera: SIMD3<Double>) -> [SIMD4<Float>] {
        guard chunks || sections || buildPlane != nil else { return [] }
        let cx = Int(floor(camera.x/16)),cz = Int(floor(camera.z/16)),reach = Self.reach
        func point(_ x: Int,_ y: Int,_ z: Int,_ kind: Float) -> SIMD4<Float> {
            SIMD4(Float(Double(x)-camera.x),Float(Double(y)-camera.y),Float(Double(z)-camera.z),kind)
        }
        var result: [SIMD4<Float>] = []
        if let bounds = buildPlane {
            let y = planeY ?? bounds.lower.y
            let centerX = min(bounds.upper.x,max(bounds.lower.x,Int(floor(camera.x))))
            let centerZ = min(bounds.upper.z,max(bounds.lower.z,Int(floor(camera.z))))
            let x0 = max(bounds.lower.x,centerX-64),x1 = min(bounds.upper.x+1,centerX+65)
            let z0 = max(bounds.lower.z,centerZ-64),z1 = min(bounds.upper.z+1,centerZ+65)
            for x in x0...x1 { result += [point(x,y,z0,x == 0 ? 5 : 2),point(x,y,z1,x == 0 ? 5 : 2)] }
            for z in z0...z1 { result += [point(x0,y,z,z == 0 ? 3 : 2),point(x1,y,z,z == 0 ? 3 : 2)] }
            if x0 <= 0,x1 >= 0,z0 <= 0,z1 >= 0 { result += [point(0,y,0,4),point(0,y+min(8,bounds.dimensions.y),0,4)] }
        }
        guard chunks || sections else { return result }
        let low = height.lowerBound,high = height.upperBound+1
        for i in -reach...(reach+1) { for j in -reach...(reach+1) {
            let x = (cx+i)*16,z = (cz+j)*16
            result += [point(x,low,z,0),point(x,high,z,0)]
        } }
        guard sections else { return result }
        let cy = Int(floor(camera.y/16))
        for level in (cy-Self.rows)...(cy+Self.rows+1) where level*16 >= low && level*16 <= high {
            let y = level*16
            for i in -reach...(reach+1) {
                result += [point((cx+i)*16,y,(cz-reach)*16,1),point((cx+i)*16,y,(cz+reach+1)*16,1)]
                result += [point((cx-reach)*16,y,(cz+i)*16,1),point((cx+reach+1)*16,y,(cz+i)*16,1)]
            }
        }
        return result
    }
    package init(chunks: Bool, sections: Bool, height: ClosedRange<Int>,buildPlane: BlockSelection? = nil,planeY: Int? = nil) {
        self.chunks = chunks
        self.sections = sections
        self.height = height
        self.buildPlane = buildPlane; self.planeY = planeY
    }
}
