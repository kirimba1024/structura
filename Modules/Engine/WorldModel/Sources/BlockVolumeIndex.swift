import Foundation

package enum BlockVolumeIndex {
    package static func index(_ p: BlockPosition,size: SIMD3<Int>) -> Int? {
        guard p.x >= 0,p.y >= 0,p.z >= 0,p.x < size.x,p.y < size.y,p.z < size.z else { return nil }
        return p.x+p.z*size.x+p.y*size.x*size.z
    }
}
