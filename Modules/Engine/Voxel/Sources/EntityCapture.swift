import Formats
import WorldModel

package enum EntityCapture {
    package static func read(
        _ selection: BlockSelection, columns: [ColumnAddress: ChunkColumn], shape: SelectionShape = .box,
        cells: Set<BlockPosition>? = nil, thickness: Int = 1, selected: WorldEntity? = nil,
        includingExternalEntities: Bool = false, scope: ObjectAnchors.Scope = .structure, check: @Sendable () throws -> Void = {}
    ) throws -> (dataVersion: Int, entities: [NBT]) {
        let parts = try roots(
            selection, columns: columns, shape: shape, cells: cells, thickness: thickness, selected: selected,
            includingExternalEntities: includingExternalEntities, check: check)
        let used = parts.filter { !$0.value.isEmpty }.keys
        let versions = Set(used.isEmpty ? columns.values.map { Optional($0.dataVersion) } : used.map { columns[$0]?.entityDataVersion })
        guard versions.count == 1, let declared = versions.first, let version = declared, version > 0, version <= Int32.max else {
            throw WorldError.invalid("Copied entities must have one known DataVersion; version conversion is not supported")
        }
        let nodes = parts.keys.sorted().flatMap { parts[$0] ?? [] }
        return (version, try EntityTree.translated(nodes, by: -selection.lower.vector, dataVersion: version, scope: selected == nil ? scope : .entity))
    }

    package static func roots(
        _ selection: BlockSelection, columns: [ColumnAddress: ChunkColumn], shape: SelectionShape = .box,
        cells: Set<BlockPosition>? = nil, thickness: Int = 1, selected: WorldEntity? = nil,
        includingExternalEntities: Bool = false, check: @Sendable () throws -> Void = {}
    ) throws -> [ColumnAddress: [NBT]] {
        try check()
        if let selected {
            let point = try EntityTree.block(selected.data)
            let owner = selected.containerColumn ?? point.column
            guard
                let current = columns[owner]?.entities.first(where: {
                    if let identity = EntityIdentity(selected.data) { return EntityIdentity($0.data) == identity }
                    return $0 == selected
                })
            else { throw WorldError.invalid("The selected entity is no longer here; select it again") }
            return [owner: [current.data]]
        }
        var result: [ColumnAddress: [NBT]] = [:]
        for address in columns.keys.sorted() {
            try check()
            result[address] = try EntityTree.roots(columns[address]!.entities).filter { node in
                try check()
                if includingExternalEntities { return true }
                let point = try EntityTree.block(node)
                return shape.contains(point, in: selection, thickness: thickness) && cells?.contains(point) != false
            }
        }
        return result
    }
}
