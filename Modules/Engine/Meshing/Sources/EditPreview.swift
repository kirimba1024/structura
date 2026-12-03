import Assets
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package enum EditPreview {
    package static let changedCellLimit = 131_072
    package struct Group: Sendable {
        package let bounds: BlockSelection
        let comparesBlocks: Bool
        let omittingUnavailableColumns: Bool

        init(bounds: BlockSelection, comparesBlocks: Bool = true, omittingUnavailableColumns: Bool = false) {
            self.bounds = bounds
            self.comparesBlocks = comparesBlocks
            self.omittingUnavailableColumns = omittingUnavailableColumns
        }

    }

    package static func groups(_ edits: [RegionEdit], check: @Sendable () throws -> Void = {}) throws -> [Group] {
        let selections = try selectionGroups(edits.filter { $0.affectedSelection != nil }, check: check)
        var roots = Set<BlockPosition>()
        for edit in edits where edit.affectedSelection == nil {
            guard let clipboard = edit.clipboard else { continue }
            try check()
            let placement = try EntityTree.translated(
                clipboard.entities ?? [], by: edit.selection.lower.vector, dataVersion: clipboard.dataVersion, scope: edit.entityScope)
            for root in placement {
                try check()
                roots.insert(try EntityTree.block(root))
            }
        }
        return selections
            + roots.sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }.map {
                Group(bounds: BlockSelection($0, $0), comparesBlocks: false)
            }
    }

    private static func selectionGroups(_ edits: [RegionEdit], check: @Sendable () throws -> Void) throws -> [Group] {
        guard !edits.isEmpty else { return [] }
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
            return Group(bounds: $0.bounds, omittingUnavailableColumns: $0.indices.allSatisfy { edits[$0].clipboardWriteColumns != nil })
        }
    }

    package static func additionalSurfaceColumns(
        before: [ColumnAddress: ChunkColumn], after: [ColumnAddress: ChunkColumn], inspected: Set<ColumnAddress>, blendsBiomes: Bool,
        check: @Sendable () throws -> Void = {}
    ) rethrows -> Set<ColumnAddress> {
        let side = ChunkLayout.side
        let radius = PreviewBlocks.repairRadius + (blendsBiomes ? BiomeBlend.radius : SectionHalo.border)
        var covered = inspected.union(after.keys)
        var additional = Set<ColumnAddress>()
        for (address, column) in after {
            try check()
            guard let original = before[address] else { continue }
            let neighbors = address.neighbors.filter { !covered.contains($0) }
            guard !neighbors.isEmpty else { continue }
            let blockPages = Set(column.sections.keys).union(original.sections.keys).compactMap { y -> (SectionPage?, SectionPage?)? in
                let a = original.sections[y]
                let b = column.sections[y]
                return a == b ? nil : (a, b)
            }
            let lightPages = (column.light ?? [:]).compactMap { y, light -> (SavedLightSampler?, SavedLightSection)? in
                light == original.light?[y] ? nil : (original.savedLight(in: y), light)
            }
            let changedObjects = original.blockEntities != column.blockEntities
            guard !blockPages.isEmpty || !lightPages.isEmpty || changedObjects else { continue }
            for neighbor in neighbors {
                let x: Range<Int> = neighbor.x < address.x ? 0..<radius : neighbor.x > address.x ? (side - radius)..<side : 0..<side
                let z: Range<Int> = neighbor.z < address.z ? 0..<radius : neighbor.z > address.z ? (side - radius)..<side : 0..<side
                func inStrip(_ object: BlockEntity) -> Bool {
                    x.contains(object.position.x & ChunkLayout.localMask) && z.contains(object.position.z & ChunkLayout.localMask)
                }
                let objectsReachStrip = changedObjects && original.blockEntities.filter(inStrip) != column.blockEntities.filter(inStrip)
                let blocksReachStrip =
                    try !objectsReachStrip
                    && blockPages.contains { old, new in
                        try check()
                        return (0..<side).contains { ly in
                            z.contains { lz in
                                x.contains { lx in (old?.state(lx, ly, lz) ?? .air) != (new?.state(lx, ly, lz) ?? .air) }
                            }
                        }
                    }
                let lightReachesStrip =
                    try !objectsReachStrip && !blocksReachStrip
                    && lightPages.contains { old, new in
                        try check()
                        return (0..<side).contains { ly in
                            z.contains { lz in
                                let row = ly * ChunkLayout.layer + lz * side
                                return x.contains { lx in old?.sample(row + lx) != new.sample(row + lx) }
                            }
                        }
                    }
                if objectsReachStrip || blocksReachStrip || lightReachesStrip {
                    covered.insert(neighbor)
                    additional.insert(neighbor)
                }
            }
        }
        return additional
    }

    package static func geometry(
        _ groups: [Group], before columns: [ColumnAddress: ChunkColumn], after prepared: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        showsRemovals: Bool = true, check: @Sendable () throws -> Void = {}
    ) throws -> PreviewGeometry {
        guard let origin = groups.first?.bounds.lower else { throw WorldError.invalid("Empty preview") }
        for group in groups {
            try group.bounds.validateEdit()
            guard group.bounds.volume <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 cells") }
        }
        var builder = PreviewGeometry.Builder(origin: origin)
        for group in groups where group.comparesBlocks {
            try check()
            let before = try ClipboardCapture.read(
                group.bounds, columns: columns, omittingUnavailableColumns: group.omittingUnavailableColumns, check: check)
            let after = try ClipboardCapture.read(
                group.bounds, columns: prepared, omittingUnavailableColumns: group.omittingUnavailableColumns, check: check)
            try builder.append(
                PreviewGeometry.build(
                    before: before.withoutEntities, after: after.withoutEntities, origin: group.bounds.lower, materials: materials,
                    context: prepared, sourceContext: columns, repairNeighbors: false, showsRemovals: showsRemovals, check: check), check: check)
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
                    guard changed.count <= changedCellLimit else { throw PreviewGeometryLimit.changedCells }
                }
            }
        }
        let relit = try relitBlocks(before: columns, after: prepared, check: check)
        if !changed.isEmpty || !relit.isEmpty {
            try builder.append(
                PreviewBlocks.build(changed: Array(changed), columns: prepared, origin: origin, materials: materials, relit: relit, check: check), check: check)
        }
        try builder.append(
            EntityPreview.prepared(before: columns, after: prepared, origin: origin, materials: materials, check: check).geometry, check: check)
        return try builder.geometry(check: check)
    }

    private static func relitBlocks(
        before: [ColumnAddress: ChunkColumn], after: [ColumnAddress: ChunkColumn], check: @Sendable () throws -> Void
    ) throws -> Set<BlockPosition> {
        var blocks = Set<BlockPosition>()
        for (address, column) in after {
            guard let original = before[address], original.light != column.light else { continue }
            for (y, light) in column.light ?? [:] where light != original.light?[y] {
                try check()
                let old = original.savedLight(in: y)
                for index in 0..<4096 where old?.sample(index) != light.sample(index) {
                    if index & 255 == 0 { try check() }
                    let point = BlockPosition(x: address.x * 16 + (index & 15), y: y * 16 + (index >> 8), z: address.z * 16 + (index >> 4 & 15))
                    for dy in -1...1 {
                        for dz in -1...1 {
                            for dx in -1...1 {
                                let owner = point + SIMD3(dx, dy, dz)
                                guard !blocks.contains(owner),
                                    let state = after[owner.column]?.sections[owner.section]?.state(owner.x & 15, owner.y & 15, owner.z & 15),
                                    !state.isAir, !state.isOmitted
                                else { continue }
                                blocks.insert(owner)
                                guard blocks.count <= 131_072 else { throw PreviewGeometryLimit.relitCells }
                            }
                        }
                    }
                }
            }
        }
        return blocks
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
