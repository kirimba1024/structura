import Voxel
import Meshing
import MapsCore
import Formats
import Assets
import Document
import WorldModel
import Foundation

package enum EditPreview {
    package struct Group: Sendable {
        package var edits: [RegionEdit]
        package var bounds: BlockSelection
        fileprivate var sourceEdits: [RegionEdit]?
        package init(edits: [RegionEdit],bounds: BlockSelection) { self.edits = edits; self.bounds = bounds }
    }

    package static func groups(_ edits: [RegionEdit],check: @Sendable () throws -> Void = {}) throws -> [Group] {
        if edits.allSatisfy({ $0.cells != nil && $0.clipboard == nil }) {
            if let bounds = try? bounds(edits) {
                var group = Group(edits: edits,bounds: bounds)
                group.sourceEdits = edits
                return [group]
            }
            var pages: [SIMD3<Int>:Set<BlockPosition>] = [:]
            for edit in edits { for point in edit.cells ?? [] where edit.selection.contains(point) {
                try check()
                pages[SIMD3(point.column.x,point.section,point.column.z),default: []].insert(point)
            } }
            return pages.keys.sorted { ($0.x,$0.y,$0.z) < ($1.x,$1.y,$1.z) }.map { key in
                let cells = pages[key]!
                let low = cells.reduce(cells.first!) { BlockPosition(x: min($0.x,$1.x),y: min($0.y,$1.y),z: min($0.z,$1.z)) }
                let high = cells.reduce(cells.first!) { BlockPosition(x: max($0.x,$1.x),y: max($0.y,$1.y),z: max($0.z,$1.z)) }
                var group = Group(edits: edits,bounds: BlockSelection(low,high))
                group.sourceEdits = edits
                return group
            }
        }
        var groups: [(indices: [Int],bounds: BlockSelection)] = []
        for (ordinal,edit) in edits.enumerated() {
            try check()
            var group = (indices: [ordinal],bounds: edit.selection),index = 0
            while index < groups.count {
                try check()
                let other = groups[index].bounds,a = group.bounds
                let touches = a.lower.x <= other.upper.x+1 && a.upper.x+1 >= other.lower.x && a.lower.y <= other.upper.y+1 && a.upper.y+1 >= other.lower.y && a.lower.z <= other.upper.z+1 && a.upper.z+1 >= other.lower.z
                if touches {
                    group.indices += groups.remove(at: index).indices
                    group.bounds = try bounds(group.indices.map { edits[$0] })
                    index = 0
                } else { index += 1 }
            }
            groups.append(group)
        }
        return try groups.map {
            try $0.bounds.validateEdit()
            guard $0.bounds.volume <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 cells") }
            var group = Group(edits: $0.indices.sorted().map { edits[$0] },bounds: $0.bounds)
            group.sourceEdits = edits
            return group
        }
    }

    private static func combined(_ groups: [Group],columns: [ColumnAddress: ChunkColumn],materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> PreviewGeometry {
        guard !groups.isEmpty else { throw WorldError.invalid("Empty preview") }
        let edits = groups.first?.sourceEdits ?? groups.flatMap(\.edits)
        var view = DocumentView()
        let placements = try edits.map { try EntityTree.translated($0.clipboard?.entities ?? [],by: $0.selection.lower.vector) }
        let inputs = try EditPreparation.Inputs(edits: edits,placements: placements,check: check)
        let addresses = Set(groups.flatMap { $0.bounds.columns })
        for address in addresses.sorted() {
            try check()
            guard let column = columns[address] else { throw WorldError.invalid("Preview is waiting for exact source blocks") }
            let changes = try EditPreparation.column(column,view: view,edits: edits,placements: placements,inputs: inputs,check: check)
            try view.apply(changes.pages,forward: true)
            if let entities = changes.entities { view.entities[address] = entities.after }
        }
        let prepared = columns.mapValues { view.column($0) }
        return try geometry(groups,before: columns,after: prepared,materials: materials,check: check)
    }

    package static func geometry(_ groups: [Group],before columns: [ColumnAddress: ChunkColumn],after prepared: [ColumnAddress: ChunkColumn],materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> PreviewGeometry {
        guard let origin = groups.first?.bounds.lower else { throw WorldError.invalid("Empty preview") }
        for group in groups {
            try group.bounds.validateEdit()
            guard group.bounds.volume <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 cells") }
        }
        let addresses = Set(groups.flatMap { $0.bounds.columns })
        var builder = PreviewGeometry.Builder(origin: origin)
        for group in groups {
            try check()
            let before = try ClipboardCapture.read(group.bounds,columns: columns,check: check)
            let after = try ClipboardCapture.read(group.bounds,columns: prepared,check: check)
            try builder.append(PreviewGeometry.build(before: before,after: after,origin: group.bounds.lower,materials: materials,
                context: prepared,repairNeighbors: false,check: check))
        }
        if !builder.replacedBlocks.isEmpty {
            try builder.append(PreviewBlocks.build(changed: builder.replacedBlocks,columns: prepared,origin: origin,materials: materials,check: check))
        }
        var geometry = builder.geometry
        for address in addresses {
            try check()
            let old = columns[address]?.entities.map { EntityTree.renderNode($0.data) } ?? []
            let new = prepared[address]?.entities.map { EntityTree.renderNode($0.data) } ?? []
            let difference = try EntityTree.difference(from: old,to: new)
            geometry.replacedEntities.formUnion(try (difference.removed+difference.added).map(EntityTree.digest))
        }
        return geometry
    }

    package static func bounds(_ edits: [RegionEdit]) throws -> BlockSelection {
        guard let first = edits.first?.selection else { throw WorldError.invalid("Empty preview") }
        var low = first.lower,high = first.upper
        for edit in edits {
            let a = edit.selection.lower,b = edit.selection.upper
            low = BlockPosition(x: min(low.x,a.x),y: min(low.y,a.y),z: min(low.z,a.z))
            high = BlockPosition(x: max(high.x,b.x),y: max(high.y,b.y),z: max(high.z,b.z))
        }
        let bounds = BlockSelection(low,high)
        try bounds.validateEdit()
        guard bounds.volume <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 cells") }
        return bounds
    }

    package static func build(_ edits: [RegionEdit],columns: [ColumnAddress: ChunkColumn],materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> PreviewGeometry {
        try combined(groups(edits,check: check),columns: columns,materials: materials,check: check)
    }
}
