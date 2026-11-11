import Formats
import Foundation
import WorldModel

package enum ClipboardCapture {
    package static func read(
        _ selection: BlockSelection, columns: [ColumnAddress: ChunkColumn], includingExternalEntities: Bool = false, check: @Sendable () throws -> Void = {}
    ) throws
        -> BlockClipboard
    {
        try check()
        let versions = Set(columns.values.map(\.dataVersion))
        guard versions.count == 1, let version = versions.first, version > 0, version <= Int32.max else {
            throw WorldError.invalid("Copied columns must have one known DataVersion; version conversion is not supported")
        }
        let size = selection.dimensions
        var palette: [BlockState] = []
        var lookup: [BlockState: UInt32] = [:]
        var indices: [UInt32] = []
        var objects: [BlockEntity] = []
        var remaps: [SIMD3<Int>: [UInt32?]] = [:]
        var missingAir: UInt32?
        func mapped(_ state: BlockState) -> UInt32 {
            if state.isOmitted { return BlockClipboard.omitted }
            if let index = lookup[state] { return index }
            let index = UInt32(palette.count)
            palette.append(state)
            lookup[state] = index
            return index
        }
        indices.reserveCapacity(selection.volume)
        for y in selection.lower.y...selection.upper.y {
            for z in selection.lower.z...selection.upper.z {
                for x in selection.lower.x...selection.upper.x {
                    if indices.count & 4095 == 0 { try check() }
                    let p = BlockPosition(x: x, y: y, z: z)
                    guard let column = columns[p.column] else { throw WorldError.invalid("The copied region is not fully available") }
                    if let page = column.sections[p.section] {
                        let source = Int(page.indices[p.index])
                        let key = SIMD3(p.column.x, p.section, p.column.z)
                        if let index = remaps[key]?[source] {
                            indices.append(index)
                        } else {
                            let index = mapped(page.palette[source])
                            remaps[key, default: Array(repeating: nil, count: page.palette.count)][source] = index
                            indices.append(index)
                        }
                    } else {
                        if missingAir == nil { missingAir = mapped(.air) }
                        indices.append(missingAir!)
                    }
                }
            }
        }
        for column in columns.values {
            for object in column.blockEntities where selection.contains(object.position) {
                objects.append(try object.translated(by: .zero - selection.lower, dataVersion: version))
            }
        }
        let local = try EntityCapture.read(selection, columns: columns, includingExternalEntities: includingExternalEntities, check: check).entities
        return BlockClipboard(
            dataVersion: version, size: size, palette: palette.isEmpty ? [BlockState.air] : palette, indices: indices, objects: objects,
            entities: local.isEmpty ? nil : local)
    }
}
