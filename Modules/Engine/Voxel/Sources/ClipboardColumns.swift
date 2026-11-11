import Formats
import Foundation
import WorldModel

package enum ClipboardColumns {
    package static func build(_ value: BlockClipboard, at origin: BlockPosition = BlockPosition.zero) throws -> [ColumnAddress: ChunkColumn] {
        try value.validate()
        let bounds = value.selection(at: origin)
        try bounds.validateDocument()
        var columns: [ColumnAddress: ChunkColumn] = [:]
        let entityRoots = try EntityTree.translated(value.entities ?? [], by: origin.vector, dataVersion: value.dataVersion, scope: value.anchorScope)
        let objects = Dictionary(grouping: try value.objects.map { try $0.translated(by: origin, dataVersion: value.dataVersion) }, by: { $0.position.column })
        let entities = try Dictionary(grouping: entityRoots, by: { try EntityTree.block($0).column })
        let addresses = Set(bounds.columns).union(entities.keys)
        guard addresses.count <= DocumentLimits.columns else { throw WorldError.invalid("Structure entities exceed the document column limit") }
        for address in addresses.sorted() {
            var sections: [Int: SectionPage] = [:]
            let x0 = max(0, bounds.lower.x - address.x * 16)
            let x1 = min(15, bounds.upper.x - address.x * 16)
            let z0 = max(0, bounds.lower.z - address.z * 16)
            let z1 = min(15, bounds.upper.z - address.z * 16)
            if x0 <= x1, z0 <= z1 {
                for sy in bounds.lower.section...bounds.upper.section {
                    let y0 = max(0, bounds.lower.y - sy * 16)
                    let y1 = min(15, bounds.upper.y - sy * 16)
                    let full = x0 == 0 && x1 == 15 && z0 == 0 && z1 == 15 && y0 == 0 && y1 == 15
                    var palette: [BlockState] = full ? [] : [BlockState.air]
                    var lookup: [BlockState: UInt16] = full ? [:] : [BlockState.air: 0]
                    var remap: [UInt32: UInt16] = [:]
                    var indices = [UInt16](repeating: 0, count: 4096)
                    for y in y0...y1 {
                        for z in z0...z1 {
                            for x in x0...x1 {
                                let p = BlockPosition(x: address.x * 16 + x, y: sy * 16 + y, z: address.z * 16 + z)
                                let local = p - origin
                                let source = value.indices[local.x + local.z * value.size.x + local.y * value.size.x * value.size.z]
                                let target: UInt16
                                if let cached = remap[source] {
                                    target = cached
                                } else {
                                    let state = source == BlockClipboard.omitted ? .omitted : value.palette[Int(source)]
                                    if let cached = lookup[state] {
                                        target = cached
                                    } else {
                                        target = UInt16(palette.count)
                                        palette.append(state)
                                        lookup[state] = target
                                    }
                                    remap[source] = target
                                }
                                indices[x + z * 16 + y * 256] = target
                            }
                        }
                    }
                    sections[sy] = SectionPage(y: sy, palette: palette, indices: indices)
                }
            }
            let nodes = try WorldEntity.read(.list(type: 10, entities[address] ?? []), dataVersion: value.dataVersion)
            columns[address] = ChunkColumn(
                address: address, dataVersion: value.dataVersion, sections: sections, sourceBytes: 0, fingerprint: 0, entities: nodes,
                blockEntities: objects[address] ?? [])
        }
        return columns
    }
}
