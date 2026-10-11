import Formats
import WorldModel
import Foundation

package enum ClipboardCapture {
    package static func read(_ selection: BlockSelection,columns: [ColumnAddress: ChunkColumn],check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        try check()
        let versions = Set(columns.values.map(\.dataVersion))
        guard versions.count == 1,let version = versions.first,version > 0,version <= Int32.max else {
            throw WorldError.invalid("Copied columns must have one known DataVersion; version conversion is not supported")
        }
        let size = selection.dimensions
        var palette: [BlockState] = [], lookup: [BlockState: UInt32] = [:], indices: [UInt32] = [], objects: [BlockEntity] = []
        indices.reserveCapacity(selection.volume)
        for y in selection.lower.y...selection.upper.y { for z in selection.lower.z...selection.upper.z { for x in selection.lower.x...selection.upper.x {
            if indices.count & 4095 == 0 { try check() }
            let p = BlockPosition(x: x,y: y,z: z)
            guard let column = columns[p.column] else { throw WorldError.invalid("The copied region is not fully available") }
            let state = column.sections[p.section]?.state(x & 15,y & 15,z & 15) ?? BlockState.air
            if state.isOmitted { indices.append(BlockClipboard.omitted); continue }
            if lookup[state] == nil { lookup[state] = UInt32(palette.count); palette.append(state) }
            indices.append(lookup[state]!)
        } } }
        for column in columns.values { for object in column.blockEntities where selection.contains(object.position) {
            let p = object.position
            objects.append(object.moved(to: BlockPosition(x: p.x-selection.lower.x,y: p.y-selection.lower.y,z: p.z-selection.lower.z)))
        } }
        let entities = try columns.keys.sorted().flatMap { try EntityTree.roots(columns[$0]!.entities) }.filter { try selection.contains(EntityTree.block($0)) }
        let local = try EntityTree.translated(entities,by: -selection.lower.vector)
        return BlockClipboard(dataVersion: version,size: size,palette: palette.isEmpty ? [BlockState.air] : palette,indices: indices,objects: objects,entities: local.isEmpty ? nil : local)
    }
}
