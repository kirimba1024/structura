import Assets
import Formats
import Voxel
import WorldModel

package enum EditPreview {
    package struct Group: Sendable {
        package let bounds: BlockSelection
    }

    package static func groups(_ edits: [RegionEdit], check: @Sendable () throws -> Void = {}) throws -> [Group] {
        if edits.allSatisfy({ $0.cells != nil && $0.clipboard == nil }) {
            if let bounds = try? bounds(edits) {
                return [Group(bounds: bounds)]
            }
            var pages: [SIMD3<Int>: Set<BlockPosition>] = [:]
            for edit in edits {
                for point in edit.cells ?? [] where edit.selection.contains(point) {
                    try check()
                    pages[SIMD3(point.column.x, point.section, point.column.z), default: []].insert(point)
                }
            }
            return pages.keys.sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }.map { key in
                let cells = pages[key]!
                let low = cells.reduce(cells.first!) { BlockPosition(x: min($0.x, $1.x), y: min($0.y, $1.y), z: min($0.z, $1.z)) }
                let high = cells.reduce(cells.first!) { BlockPosition(x: max($0.x, $1.x), y: max($0.y, $1.y), z: max($0.z, $1.z)) }
                return Group(bounds: BlockSelection(low, high))
            }
        }
        var groups: [(indices: [Int], bounds: BlockSelection)] = []
        for (ordinal, edit) in edits.enumerated() {
            try check()
            var group = (indices: [ordinal], bounds: edit.selection)
            var index = 0
            while index < groups.count {
                try check()
                let other = groups[index].bounds
                let a = group.bounds
                let touches =
                    a.lower.x <= other.upper.x + 1 && a.upper.x + 1 >= other.lower.x && a.lower.y <= other.upper.y + 1 && a.upper.y + 1 >= other.lower.y
                    && a.lower.z <= other.upper.z + 1 && a.upper.z + 1 >= other.lower.z
                if touches {
                    group.indices += groups.remove(at: index).indices
                    group.bounds = try bounds(group.indices.map { edits[$0] })
                    index = 0
                } else {
                    index += 1
                }
            }
            groups.append(group)
        }
        return try groups.map {
            try $0.bounds.validateEdit()
            guard $0.bounds.volume <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 cells") }
            return Group(bounds: $0.bounds)
        }
    }

    package static func geometry(
        _ groups: [Group], before columns: [ColumnAddress: ChunkColumn], after prepared: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        check: @Sendable () throws -> Void = {}
    ) throws -> PreviewGeometry {
        guard let origin = groups.first?.bounds.lower else { throw WorldError.invalid("Empty preview") }
        for group in groups {
            try group.bounds.validateEdit()
            guard group.bounds.volume <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 cells") }
        }
        let addresses = Set(groups.flatMap { $0.bounds.columns })
        var builder = PreviewGeometry.Builder(origin: origin)
        for group in groups {
            try check()
            let before = try ClipboardCapture.read(group.bounds, columns: columns, check: check)
            let after = try ClipboardCapture.read(group.bounds, columns: prepared, check: check)
            try builder.append(
                PreviewGeometry.build(
                    before: before, after: after, origin: group.bounds.lower, materials: materials,
                    context: prepared, repairNeighbors: false, check: check), check: check)
        }
        var changed = Set(builder.replacedBlocks)
        for (address, column) in prepared {
            guard let before = columns[address] else { continue }
            for y in Set(column.sections.keys).union(before.sections.keys) {
                try check()
                let old = before.sections[y]
                let new = column.sections[y]
                guard old != new else { continue }
                for index in 0..<4096 {
                    if index & 255 == 0 { try check() }
                    let x = index & 15
                    let z = (index >> 4) & 15
                    let height = index >> 8
                    guard (old?.state(x, height, z) ?? .air) != (new?.state(x, height, z) ?? .air) else { continue }
                    changed.insert(BlockPosition(x: address.x * 16 + x, y: y * 16 + height, z: address.z * 16 + z))
                    guard changed.count <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 changed cells") }
                }
            }
        }
        if !changed.isEmpty {
            try builder.append(
                PreviewBlocks.build(changed: Array(changed), columns: prepared, origin: origin, materials: materials, check: check), check: check)
        }
        var geometry = try builder.geometry(check: check)
        for address in addresses {
            try check()
            let old = columns[address]?.entities.map { EntityTree.renderNode($0.data) } ?? []
            let new = prepared[address]?.entities.map { EntityTree.renderNode($0.data) } ?? []
            let difference = try EntityTree.difference(from: old, to: new)
            geometry.replacedEntities.formUnion(try (difference.removed + difference.added).map(EntityTree.digest))
        }
        return geometry
    }

    private static func bounds(_ edits: [RegionEdit]) throws -> BlockSelection {
        guard let first = edits.first?.selection else { throw WorldError.invalid("Empty preview") }
        var low = first.lower
        var high = first.upper
        for edit in edits {
            let a = edit.selection.lower
            let b = edit.selection.upper
            low = BlockPosition(x: min(low.x, a.x), y: min(low.y, a.y), z: min(low.z, a.z))
            high = BlockPosition(x: max(high.x, b.x), y: max(high.y, b.y), z: max(high.z, b.z))
        }
        let bounds = BlockSelection(low, high)
        try bounds.validateEdit()
        guard bounds.volume <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 cells") }
        return bounds
    }

}
