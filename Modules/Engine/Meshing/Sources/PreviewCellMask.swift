import Voxel
import WorldModel
import Foundation

package struct PreviewCellMask: Sendable {
    package let origin: BlockPosition
    package let slots: [SIMD4<Int32>]

    package init(_ points: [BlockPosition],origin: BlockPosition) {
        self.origin = origin
        let unique = Set(points)
        var size = 1
        while size < unique.count*2 { size *= 2 }
        var slots = [SIMD4<Int32>](repeating: .zero,count: size)
        for point in unique {
            let key = SIMD3<Int32>(Int32(point.x-origin.x),Int32(point.y-origin.y),Int32(point.z-origin.z))
            var index = Int(Self.hash(key)) & (size-1)
            while slots[index].w != 0 { index = (index+1) & (size-1) }
            slots[index] = SIMD4(key,1)
        }
        self.slots = slots
    }

    package static func hash(_ key: SIMD3<Int32>) -> UInt32 {
        (UInt32(bitPattern: key.x) &* 73_856_093) ^ (UInt32(bitPattern: key.y) &* 19_349_663) ^ (UInt32(bitPattern: key.z) &* 83_492_791)
    }

    package func contains(_ point: BlockPosition) -> Bool {
        let key = SIMD3<Int32>(Int32(point.x-origin.x),Int32(point.y-origin.y),Int32(point.z-origin.z))
        var index = Int(Self.hash(key)) & (slots.count-1)
        while slots[index].w != 0 {
            if SIMD3(slots[index].x,slots[index].y,slots[index].z) == key { return true }
            index = (index+1) & (slots.count-1)
        }
        return false
    }
}
