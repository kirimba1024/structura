import Formats
import Foundation
import WorldModel

package struct GroundLayer: Sendable {
    package let value: BlockClipboard
    package let changed: Int
    package let protected: Int

    package static func heightRange(minimum: Int, maximum: Int) throws -> ClosedRange<Int> {
        guard minimum <= maximum else { throw WorldError.invalid("Layer minimum Y must not exceed maximum Y") }
        return minimum...maximum
    }

    package static func build(
        _ source: BlockClipboard, origin: BlockPosition, minimum: Int, maximum: Int, filter: String,
        replacement: BlockState?, check: () throws -> Void = {}
    ) throws -> Self {
        try source.validate()
        let heights = try heightRange(minimum: minimum, maximum: maximum)
        let rule = try BlockExpression.predicate(filter)
        var palette = source.palette
        var indices = source.indices
        let state = replacement ?? BlockState.air
        let target: UInt32
        if let index = palette.firstIndex(of: state) {
            target = UInt32(index)
        } else {
            target = UInt32(palette.count)
            palette.append(state)
        }
        var protected = Set(source.objects.map(\.position))
        for entity in try WorldEntity.read(source.entities.map { .list(type: 10, $0) }) { protected.insert(try EntityTree.block(entity.data)) }
        var changed = 0
        var skipped = 0
        for i in source.indices.indices {
            if i & 4095 == 0 { try check() }
            guard source.indices[i] != BlockClipboard.omitted else { continue }
            let local = BlockPosition(x: i % source.size.x, y: i / (source.size.x * source.size.z), z: (i / source.size.x) % source.size.z)
            let point = origin + local
            let existing = source.palette[Int(source.indices[i])]
            guard !existing.isAir, heights.contains(point.y), rule.matches(existing, at: point, object: nil), existing != state else { continue }
            if protected.contains(local) {
                skipped += 1
                continue
            }
            indices[i] = target
            changed += 1
        }
        let result = BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: palette, indices: indices, objects: source.objects, entities: source.entities,
            entityScope: source.anchorScope)
        return Self(value: try result.compactingPalette(), changed: changed, protected: skipped)
    }
    package init(value: BlockClipboard, changed: Int, protected: Int) {
        self.value = value
        self.changed = changed
        self.protected = protected
    }
}
