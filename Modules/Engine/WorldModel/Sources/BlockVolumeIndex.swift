import Foundation

package enum BlockVolumeIndex {
    package static func index(_ position: BlockPosition, size: SIMD3<Int>) -> Int? {
        guard position.x >= 0, position.y >= 0, position.z >= 0, position.x < size.x, position.y < size.y, position.z < size.z else { return nil }
        return position.x + position.z * size.x + position.y * size.x * size.z
    }
}
