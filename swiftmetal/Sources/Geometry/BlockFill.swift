import Foundation

struct BlockFill {
    static let air = BlockState(name: "minecraft:air",properties: [:])

    static func changes(in source: ChunkColumn,view: DocumentView,selection: BlockSelection,state: BlockState) throws -> (pages: [PageChange],count: Int) {
        try changes(in: source,view: view,edit: RegionEdit(selection: selection,state: state))
    }

    static func changes(in source: ChunkColumn,view: DocumentView,edit: RegionEdit) throws -> (pages: [PageChange],count: Int) {
        if let clipboard = edit.clipboard,clipboard.dataVersion != source.dataVersion {
            throw WorldError.invalid("Clipboard DataVersion \(clipboard.dataVersion) does not match destination \(source.dataVersion); version conversion is not supported")
        }
        guard edit.changesBlocks else { return ([],0) }
        let selection = edit.selection, column = view.column(source), address = column.address
        var changes: [PageChange] = [], count = 0
        let x0 = max(0,selection.lower.x-address.x*16),x1 = min(15,selection.upper.x-address.x*16)
        let z0 = max(0,selection.lower.z-address.z*16),z1 = min(15,selection.upper.z-address.z*16)
        for sy in selection.lower.section...selection.upper.section {
            let key = PageAddress(column: address,y: sy)
            let base = column.sections[sy] ?? SectionPage(y: sy,palette: [air],indices: [UInt16](repeating: 0,count: 4096))
            var palette = base.palette, indices = base.indices, changed = Set<Int>()
            var lookup = Dictionary(palette.enumerated().map { ($0.element,UInt16($0.offset)) },uniquingKeysWith: { first,_ in first })
            var pasted: [BlockPosition: BlockEntity] = [:]
            if let clipboard = edit.clipboard {
                for object in clipboard.objects {
                    let p = object.position
                    let moved = object.moved(to: BlockPosition(x: p.x+selection.lower.x,y: p.y+selection.lower.y,z: p.z+selection.lower.z))
                    if moved.position.column == address && moved.position.section == sy { pasted[moved.position] = moved }
                }
            }
            let existing = Dictionary(uniqueKeysWithValues: column.blockEntities.filter { $0.position.section == sy }.map { ($0.position,$0) })
            let y0 = max(0,selection.lower.y-sy*16),y1 = min(15,selection.upper.y-sy*16)
            for y in y0...y1 { for z in z0...z1 { for x in x0...x1 {
                let i = x+z*16+y*256
                let p = BlockPosition(x: address.x*16+x,y: sy*16+y,z: address.z*16+z), old = palette[Int(indices[i])]
                guard edit.shape.contains(p,in: selection,thickness: edit.thickness),edit.cells?.contains(p) != false,
                      edit.matching == nil || edit.matching == old,
                      edit.predicate.matches(old,at: p,object: existing[p]) else { continue }
                let local = BlockPosition(x: p.x-selection.lower.x,y: p.y-selection.lower.y,z: p.z-selection.lower.z)
                let state: BlockState
                if let clipboard = edit.clipboard {
                    guard let copied = clipboard.state(local),copied.name != "minecraft:structure_void",edit.includeAir || !copied.isAir else { continue }
                    state = copied
                } else { state = edit.shape == .hollow && !SelectionShape.shell.contains(p,in: selection,thickness: edit.thickness) ? air : edit.pattern?.state(at: p,in: selection) ?? edit.state }
                guard old != state || (edit.clipboard != nil && existing[p] != pasted[p]) else { continue }
                if lookup[state] == nil { lookup[state] = UInt16(palette.count); palette.append(state) }
                indices[i] = lookup[state]!; changed.insert(i)
            } } }
            guard !changed.isEmpty else { continue }
            var remap: [UInt16: UInt16] = [:], compact: [BlockState] = []
            for i in indices.indices {
                let old = indices[i]
                if remap[old] == nil { remap[old] = UInt16(compact.count); compact.append(palette[Int(old)]) }
                indices[i] = remap[old]!
            }
            let previous = view.pages[address]?[sy]
            let removed = column.blockEntities.filter { $0.position.section == sy && changed.contains($0.position.index) }.map(\.position)
            let retainedObjects = (previous?.addedObjects ?? []).filter { !changed.contains($0.position.index) }
            let additions = retainedObjects+pasted.values.filter { changed.contains($0.position.index) }
            let patch = PagePatch(page: SectionPage(y: sy,palette: compact,indices: indices),
                removedObjects: Array(Set((previous?.removedObjects ?? [])+removed)),addedObjects: additions.isEmpty ? nil : additions)
            changes.append(PageChange(address: key,before: previous,after: patch)); count += changed.count
        }
        return (changes,count)
    }
}
