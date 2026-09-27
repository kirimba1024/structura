import Foundation

struct BlockFill {
    static let air = BlockState(name: "minecraft:air",properties: [:])

    static func changes(in source: ChunkColumn,view: DocumentView,selection: BlockSelection,state: BlockState) throws -> (pages: [PageChange],count: Int) {
        let column = view.column(source), address = column.address
        var changes: [PageChange] = [], count = 0
        let x0 = max(0,selection.lower.x-address.x*16),x1 = min(15,selection.upper.x-address.x*16)
        let z0 = max(0,selection.lower.z-address.z*16),z1 = min(15,selection.upper.z-address.z*16)
        for sy in selection.lower.section...selection.upper.section {
            let key = PageAddress(column: address,y: sy)
            let base = column.sections[sy] ?? SectionPage(y: sy,palette: [air],indices: [UInt16](repeating: 0,count: 4096))
            var palette = base.palette, indices = base.indices, changed = Set<Int>()
            let target: UInt16
            if let index = palette.firstIndex(of: state) { target = UInt16(index) }
            else { target = UInt16(palette.count); palette.append(state) }
            let y0 = max(0,selection.lower.y-sy*16),y1 = min(15,selection.upper.y-sy*16)
            for y in y0...y1 { for z in z0...z1 { for x in x0...x1 {
                let i = x+z*16+y*256
                if palette[Int(indices[i])] != state { indices[i] = target; changed.insert(i) }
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
            let patch = PagePatch(page: SectionPage(y: sy,palette: compact,indices: indices),removedObjects: (previous?.removedObjects ?? [])+removed)
            changes.append(PageChange(address: key,before: previous,after: patch)); count += changed.count
        }
        return (changes,count)
    }
}
