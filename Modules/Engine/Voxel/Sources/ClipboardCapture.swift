import Formats
import Foundation
import WorldModel

package enum ClipboardCapture {
    package static func validateQuarantine(
        in selection: BlockSelection, columns: [ColumnAddress: ChunkColumn], shape: SelectionShape = .box,
        cells: Set<BlockPosition>? = nil, thickness: Int = 1, includingEntities: Bool = true, check: @Sendable () throws -> Void = {}
    ) throws {
        try check()
        try selection.validateEdit()
        func includes(_ point: BlockPosition) -> Bool {
            shape.contains(point, in: selection, thickness: thickness) && cells?.contains(point) != false
        }
        var maskColumns: Set<ColumnAddress>?
        func intersects(_ address: ColumnAddress) throws -> Bool {
            if let cells {
                if maskColumns == nil {
                    var selected: Set<ColumnAddress> = []
                    for (index, point) in cells.enumerated() {
                        if index & 4095 == 0 { try check() }
                        if includes(point) { selected.insert(point.column) }
                    }
                    maskColumns = selected
                }
                return maskColumns?.contains(address) == true
            }
            let lower = selection.lower.column
            let upper = selection.upper.column
            guard (lower.x...upper.x).contains(address.x), (lower.z...upper.z).contains(address.z) else { return false }
            let x0 = max(selection.lower.x, address.x * 16)
            let x1 = min(selection.upper.x, address.x * 16 + 15)
            let z0 = max(selection.lower.z, address.z * 16)
            let z1 = min(selection.upper.z, address.z * 16 + 15)
            guard x0 <= x1, z0 <= z1 else { return false }
            if shape == .box { return true }
            var visited = 0
            for y in selection.lower.y...selection.upper.y {
                for z in z0...z1 {
                    for x in x0...x1 {
                        if visited & 4095 == 0 { try check() }
                        visited += 1
                        if includes(BlockPosition(x: x, y: y, z: z)) { return true }
                    }
                }
            }
            return false
        }
        for (address, column) in columns.sorted(by: { $0.key < $1.key }) {
            try check()
            var overlaps: Bool?
            for record in column.quarantined ?? [] {
                try check()
                let entity = record.folder == "entities" || record.path.last == "Entities"
                if entity, !includingEntities { continue }
                let point = entity ? record.position.flatMap { try? BlockPosition.containing($0) } : record.blockPosition
                if let point {
                    if !includes(point) { continue }
                } else {
                    if overlaps == nil { overlaps = try intersects(address) }
                    if overlaps == false { continue }
                }
                throw WorldError.invalid(
                    "Saved \(entity ? "entity" : "block") data in chunk \(address.x), \(address.z) needs review in Issues before copying or moving this selection"
                )
            }
        }
    }

    package static func read(
        _ selection: BlockSelection, columns: [ColumnAddress: ChunkColumn], includingExternalEntities: Bool = false,
        includingEntities: Bool = true, requireUniformEntityVersion: Bool = false, scope: ObjectAnchors.Scope = .structure,
        check: @Sendable () throws -> Void = {}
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
        var local: [NBT] = []
        if includingEntities {
            let parts = try EntityCapture.roots(selection, columns: columns, includingExternalEntities: includingExternalEntities, check: check)
            for address in parts.keys.sorted() {
                try check()
                let roots = parts[address] ?? []
                let entityVersion = columns[address]?.entityDataVersion
                if requireUniformEntityVersion, !roots.isEmpty, entityVersion != version {
                    throw WorldError.invalid("Blocks and entities have different or unknown DataVersion; version conversion is not supported")
                }
                local += try EntityTree.translated(roots, by: -selection.lower.vector, dataVersion: entityVersion, scope: scope)
            }
        }
        return BlockClipboard(
            dataVersion: version, size: size, palette: palette.isEmpty ? [BlockState.air] : palette, indices: indices, objects: objects,
            entities: local.isEmpty ? nil : local, entityScope: scope)
    }
}
