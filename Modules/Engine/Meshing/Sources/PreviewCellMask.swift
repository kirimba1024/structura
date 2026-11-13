import Foundation
import Voxel
import WorldModel

package struct PreviewCellMask: Sendable {
    package let origin: BlockPosition
    package let sourceOrigin: BlockPosition?
    package let slots: [SIMD4<Int32>]

    package init(
        _ points: [BlockPosition], origin: BlockPosition, source: PreviewGeometry.SourceMask? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws {
        try check()
        self.origin = origin
        func deduplicated(_ points: [BlockPosition]) throws -> Set<BlockPosition> {
            var result = Set<BlockPosition>()
            result.reserveCapacity(points.count)
            for (index, point) in points.enumerated() {
                if index & 4095 == 0 { try check() }
                result.insert(point)
            }
            return result
        }
        let unique = try deduplicated(points)
        let fixed = try deduplicated(source?.blocks ?? [])
        sourceOrigin = fixed.isEmpty ? nil : source?.origin
        var size = 1
        while size < (unique.count + fixed.count) * 2 { size *= 2 }
        try check()
        var slots = [SIMD4<Int32>](repeating: .zero, count: size)
        for (points, origin, tag) in [(unique, origin, Int32(1)), (fixed, source?.origin ?? origin, Int32(2))] {
            for (ordinal, point) in points.enumerated() {
                if ordinal & 4095 == 0 { try check() }
                let key = SIMD3<Int32>(Int32(point.x - origin.x), Int32(point.y - origin.y), Int32(point.z - origin.z))
                var index = Int(Self.hash(key) ^ UInt32(tag - 1)) & (size - 1)
                var probes = 0
                while slots[index].w != 0 {
                    probes += 1
                    if probes & 255 == 0 { try check() }
                    index = (index + 1) & (size - 1)
                }
                slots[index] = SIMD4(key, tag)
            }
        }
        try check()
        self.slots = slots
    }

    package static func hash(_ key: SIMD3<Int32>) -> UInt32 {
        (UInt32(bitPattern: key.x) &* 73_856_093) ^ (UInt32(bitPattern: key.y) &* 19_349_663) ^ (UInt32(bitPattern: key.z) &* 83_492_791)
    }

    package func contains(_ point: BlockPosition) -> Bool {
        contains(point, origin: origin, tag: 1)
    }

    package func containsSource(_ point: BlockPosition) -> Bool {
        sourceOrigin.map { contains(point, origin: $0, tag: 2) } ?? false
    }

    private func contains(_ point: BlockPosition, origin: BlockPosition, tag: Int32) -> Bool {
        let key = SIMD3<Int32>(Int32(point.x - origin.x), Int32(point.y - origin.y), Int32(point.z - origin.z))
        var index = Int(Self.hash(key) ^ UInt32(tag - 1)) & (slots.count - 1)
        while slots[index].w != 0 {
            if slots[index].w == tag, SIMD3(slots[index].x, slots[index].y, slots[index].z) == key { return true }
            index = (index + 1) & (slots.count - 1)
        }
        return false
    }
}
