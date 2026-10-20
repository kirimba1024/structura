import WorldModel
import Formats
import Foundation

package struct SectionEdit: Sendable {
    package let page: SectionPage
    package let changedCells: Set<Int>
    package let removedObjects: [BlockPosition]
    package let addedObjects: [BlockEntity]
    package init(page: SectionPage, changedCells: Set<Int>, removedObjects: [BlockPosition], addedObjects: [BlockEntity]) {
        self.page = page
        self.changedCells = changedCells
        self.removedObjects = removedObjects
        self.addedObjects = addedObjects
    }
}

package enum BlockFill {
    package static func pastedObjects(_ edit: RegionEdit,check: @Sendable () throws -> Void = {}) throws -> [ColumnAddress: [Int: [BlockPosition: BlockEntity]]] {
        var columns: [ColumnAddress: [Int: [BlockPosition: BlockEntity]]] = [:]
        for object in edit.clipboard?.objects ?? [] {
            try check()
            let moved = try object.translated(by: edit.selection.lower,dataVersion: edit.clipboard?.dataVersion),point = moved.position
            columns[point.column,default: [:]][point.section,default: [:]][point] = moved
        }
        return columns
    }

    package static func changes(in column: ChunkColumn,edit: RegionEdit,objects: [Int: [BlockPosition: BlockEntity]]? = nil,blockRegistry: JavaBlockRegistry.Schema? = nil,check: @Sendable () throws -> Void = {}) throws -> [SectionEdit] {
        try check()
        if let clipboard = edit.clipboard,clipboard.dataVersion != column.dataVersion {
            throw WorldError.invalid("Clipboard DataVersion \(clipboard.dataVersion) does not match destination \(column.dataVersion); version conversion is not supported")
        }
        guard edit.changesBlocks else { return [] }
        let selection = edit.selection,address = column.address
        let x0 = max(0,selection.lower.x-address.x*16),x1 = min(15,selection.upper.x-address.x*16)
        let z0 = max(0,selection.lower.z-address.z*16),z1 = min(15,selection.upper.z-address.z*16)
        guard x0 <= x1,z0 <= z1 else { return [] }
        let pastedSections = try objects ?? pastedObjects(edit,check: check)[address] ?? [:]
        let existingSections = Dictionary(grouping: column.blockEntities,by: { $0.position.section }).mapValues {
            Dictionary(uniqueKeysWithValues: $0.map { ($0.position,$0) })
        }
        var changes: [SectionEdit] = []
        let acceptsEveryState: Bool
        if case .any = edit.predicate { acceptsEveryState = edit.matching == nil }
        else { acceptsEveryState = false }
        let stateOnly = !acceptsEveryState && edit.predicate.isStateOnly
        let wholeSections = x0 == 0 && x1 == 15 && z0 == 0 && z1 == 15 && edit.shape == .box && edit.cells == nil &&
            edit.clipboard == nil && edit.pattern == nil && edit.predicate.isStateOnly
        let selectedSections = edit.cells.map { Set($0.lazy.filter { $0.column == address }.map(\.section)) }
        for sy in selection.lower.section...selection.upper.section where selectedSections?.contains(sy) != false {
            try check()
            let base = column.sections[sy] ?? SectionPage(y: sy,palette: [BlockState.air],indices: [UInt16](repeating: 0,count: 4096))
            let pasted = pastedSections[sy] ?? [:],existing = existingSections[sy] ?? [:]
            let y0 = max(0,selection.lower.y-sy*16),y1 = min(15,selection.upper.y-sy*16)
            if wholeSections && y0 == 0 && y1 == 15 {
                if let change = try replacingPalette(in: base,edit: edit,objects: existing,registry: blockRegistry) { changes.append(change) }
                continue
            }
            var palette = base.palette,indices = Array(base.indices),changed = Set<Int>()
            var matches: [Bool?] = stateOnly ? Array(repeating: nil,count: base.palette.count) : []
            var lookup = Dictionary(palette.enumerated().map { ($0.element,UInt16($0.offset)) },uniquingKeysWith: { first,_ in first })
            var validated = blockRegistry == nil ? [] : Array(repeating: false,count: palette.count)
            var preserved = Set<SIMD2<UInt16>>()
            for y in y0...y1 { for z in z0...z1 { for x in x0...x1 {
                let i = x+z*16+y*256
                let id = Int(indices[i]),old = palette[id]
                let p = BlockPosition(x: address.x*16+x,y: sy*16+y,z: address.z*16+z)
                guard edit.shape.contains(p,in: selection,thickness: edit.thickness),edit.cells?.contains(p) != false else { continue }
                if !acceptsEveryState {
                    let accepted: Bool
                    if stateOnly,let cached = matches[id] { accepted = cached }
                    else {
                        accepted = (edit.matching == nil || edit.matching == old) && edit.predicate.matches(old,at: p,object: existing[p])
                        if stateOnly { matches[id] = accepted }
                    }
                    guard accepted else { continue }
                }
                let local = BlockPosition(x: p.x-selection.lower.x,y: p.y-selection.lower.y,z: p.z-selection.lower.z)
                let state: BlockState
                if let clipboard = edit.clipboard {
                    guard let copied = clipboard.state(local),copied.name != "minecraft:structure_void",edit.includeAir || !copied.isAir else { continue }
                    state = copied
                } else {
                    state = edit.shape == .hollow && !SelectionShape.shell.contains(p,in: selection,thickness: edit.thickness)
                        ? BlockState.air : edit.pattern?.state(at: p,in: selection) ?? edit.state
                }
                guard old != state || (edit.clipboard != nil && existing[p] != pasted[p]) else { continue }
                let target: UInt16
                if let existing = lookup[state] { target = existing }
                else {
                    target = UInt16(palette.count); lookup[state] = target; palette.append(state)
                    if blockRegistry != nil { validated.append(false) }
                }
                if let registry = blockRegistry,!validated[Int(target)] {
                    let transition = SIMD2(UInt16(id),target)
                    if !preserved.contains(transition) {
                        if registry.restriction(state) == nil { validated[Int(target)] = true }
                        else {
                            if let reason = registry.restriction(state,preserving: old) { throw WorldError.invalid(reason) }
                            preserved.insert(transition)
                        }
                    }
                }
                indices[i] = target
                changed.insert(i)
            } } }
            guard !changed.isEmpty else { continue }
            var remap: [UInt16: UInt16] = [:],compact: [BlockState] = []
            for i in indices.indices {
                let old = indices[i]
                if remap[old] == nil { remap[old] = UInt16(compact.count); compact.append(palette[Int(old)]) }
                indices[i] = remap[old]!
            }
            let removed = existing.values.filter { changed.contains($0.position.index) }.map(\.position)
            let additions = pasted.values.filter { changed.contains($0.position.index) }
            changes.append(SectionEdit(page: SectionPage(y: sy,palette: compact,indices: indices),changedCells: changed,
                removedObjects: removed,addedObjects: additions))
        }
        return changes
    }

    private static func replacingPalette(in base: SectionPage,edit: RegionEdit,objects: [BlockPosition: BlockEntity],
                                         registry: JavaBlockRegistry.Schema?) throws -> SectionEdit? {
        var targets = [UInt16?](repeating: nil,count: base.palette.count)
        var replaces = [Bool](repeating: false,count: base.palette.count)
        var palette: [BlockState] = [],lookup: [BlockState: UInt16] = [:]
        var indices: [UInt16]?,changed = Set<Int>()
        for (i,id) in base.indices.enumerated() {
            let source = Int(id),target: UInt16
            if let cached = targets[source] { target = cached }
            else {
                let old = base.palette[source]
                let replace = old != edit.state && (edit.matching == nil || edit.matching == old) &&
                    edit.predicate.matches(old,at: .zero,object: nil)
                let state = replace ? edit.state : old
                if replace,let reason = registry?.restriction(state,preserving: old) { throw WorldError.invalid(reason) }
                if let existing = lookup[state] { target = existing }
                else {
                    target = UInt16(palette.count); lookup[state] = target; palette.append(state)
                }
                targets[source] = target; replaces[source] = replace
            }
            if target != id && indices == nil { indices = Array(base.indices) }
            if indices != nil { indices![i] = target }
            if replaces[source] { changed.insert(i) }
        }
        guard !changed.isEmpty else { return nil }
        let page = SectionPage(y: base.y,palette: palette,indices: indices.map(SectionIndices.init) ?? base.indices)
        return SectionEdit(page: page,changedCells: changed,
            removedObjects: objects.values.filter { changed.contains($0.position.index) }.map(\.position),addedObjects: [])
    }
}
