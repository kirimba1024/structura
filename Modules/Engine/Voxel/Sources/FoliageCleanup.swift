import Assets
import WorldModel
import Foundation

package struct FoliageCleanup: Sendable {
    package let value: BlockClipboard
    package let removed: Int
    package let protected: Int

    package static func build(_ source: BlockClipboard,guide: ResourceGuide?,keepCrops: Bool = true,
                      check: @Sendable () throws -> Void = {}) throws -> Self {
        try source.validate()
        let matches = source.palette.map { !$0.isAir && !$0.isOmitted && BlockTraits($0,guide: guide).foliage }
        let crops = source.palette.map { BlockTraits($0,guide: guide).crop }
        let protectedCells = Set(source.objects.map { $0.position.x+$0.position.z*source.size.x+$0.position.y*source.size.x*source.size.z })
        var palette = source.palette
        let air: UInt32
        if let found = palette.firstIndex(of: BlockState.air) { air = UInt32(found) }
        else { air = UInt32(palette.count); palette.append(BlockState.air) }
        var indices = source.indices,removed = 0,protected = 0
        for i in indices.indices {
            if i & 4095 == 0 { try check() }
            let id = indices[i]
            guard id != BlockClipboard.omitted,matches[Int(id)] else { continue }
            if protectedCells.contains(i) || keepCrops && crops[Int(id)] { protected += 1; continue }
            indices[i] = air; removed += 1
        }
        return Self(value: BlockClipboard(dataVersion: source.dataVersion,size: source.size,palette: palette,indices: indices,
            objects: source.objects,entities: source.entities,entityScope: source.anchorScope),removed: removed,protected: protected)
    }
    package init(value: BlockClipboard, removed: Int, protected: Int) {
        self.value = value
        self.removed = removed
        self.protected = protected
    }

}
