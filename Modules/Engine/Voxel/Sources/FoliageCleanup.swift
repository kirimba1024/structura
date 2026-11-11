import Assets
import Foundation
import WorldModel

package struct FoliageCleanup: Sendable {
    package let value: BlockClipboard
    package let removed: Int
    package let protected: Int

    package static func build(
        _ source: BlockClipboard, guide: ResourceGuide?, keepCrops: Bool = true,
        check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try source.validate()
        let matches = source.palette.map { !$0.isAir && !$0.isOmitted && BlockTraits($0, guide: guide).foliage }
        let crops = source.palette.map { BlockTraits($0, guide: guide).crop }
        let protectedCells = Set(source.objects.map { $0.position.x + $0.position.z * source.size.x + $0.position.y * source.size.x * source.size.z })
        var palette = source.palette
        var replacements: [UInt32: UInt32] = [:]
        let erase = BlockPattern.Entry(state: .air, weight: 1, retainsWater: true)
        var indices = source.indices
        var removed = 0
        var protected = 0
        for i in indices.indices {
            if i & 4095 == 0 { try check() }
            let id = indices[i]
            guard id != BlockClipboard.omitted, matches[Int(id)] else { continue }
            if protectedCells.contains(i) || keepCrops && crops[Int(id)] {
                protected += 1
                continue
            }
            if replacements[id] == nil {
                let state = try SurfacePlacement.waterState(erase, replacing: source.palette[Int(id)], dataVersion: source.dataVersion)
                if let found = palette.firstIndex(of: state) {
                    replacements[id] = UInt32(found)
                } else {
                    replacements[id] = UInt32(palette.count)
                    palette.append(state)
                }
            }
            indices[i] = replacements[id]!
            removed += 1
        }
        return Self(
            value: BlockClipboard(
                dataVersion: source.dataVersion, size: source.size, palette: palette, indices: indices,
                objects: source.objects, entities: source.entities, entityScope: source.anchorScope), removed: removed, protected: protected)
    }
    package init(value: BlockClipboard, removed: Int, protected: Int) {
        self.value = value
        self.removed = removed
        self.protected = protected
    }

}
