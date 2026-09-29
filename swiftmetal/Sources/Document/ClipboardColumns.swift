import Foundation

extension BlockClipboard {
    func columns(at origin: BlockPosition = BlockPosition(x: 0,y: 0,z: 0)) throws -> [ColumnAddress: ChunkColumn] {
        try validate()
        let bounds = selection(at: origin)
        try bounds.validateDocument()
        var columns: [ColumnAddress: ChunkColumn] = [:]
        let entityRoots = try EntityTree.translated(entities ?? [],by: origin.vector)
        guard try entityRoots.allSatisfy({ try bounds.contains(EntityTree.block($0)) }) else { throw WorldError.invalid("Structure entities outside its bounds require explicit region selection") }
        for address in bounds.columns {
            var sections: [Int: SectionPage] = [:]
            for sy in bounds.lower.section...bounds.upper.section {
                var palette: [BlockState] = [], lookup: [BlockState: UInt16] = [:], indices: [UInt16] = []
                for y in 0..<16 { for z in 0..<16 { for x in 0..<16 {
                    let p = BlockPosition(x: address.x*16+x,y: sy*16+y,z: address.z*16+z)
                    let local = BlockPosition(x: p.x-origin.x,y: p.y-origin.y,z: p.z-origin.z)
                    let state = bounds.contains(p) ? self.state(local) ?? .omitted : BlockFill.air
                    if lookup[state] == nil { lookup[state] = UInt16(palette.count); palette.append(state) }
                    indices.append(lookup[state]!)
                } } }
                sections[sy] = SectionPage(y: sy,palette: palette,indices: indices)
            }
            let objects = self.objects.map { o in o.moved(to: BlockPosition(x: o.position.x+origin.x,y: o.position.y+origin.y,z: o.position.z+origin.z)) }.filter { $0.position.column == address }
            let entities = try WorldEntity.read(.list(type: 10,entityRoots.filter { try EntityTree.block($0).column == address }))
            columns[address] = ChunkColumn(address: address,dataVersion: self.dataVersion,sections: sections,sourceBytes: 0,fingerprint: 0,entities: entities,blockEntities: objects)
        }
        return columns
    }
}
