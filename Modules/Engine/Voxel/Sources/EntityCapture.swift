import Formats
import WorldModel

package enum EntityCapture {
    package static func read(
        _ selection: BlockSelection, columns: [ColumnAddress: ChunkColumn], shape: SelectionShape = .box,
        cells: Set<BlockPosition>? = nil, thickness: Int = 1, selected: WorldEntity? = nil,
        includingExternalEntities: Bool = false, check: @Sendable () throws -> Void = {}
    ) throws -> (dataVersion: Int, entities: [NBT]) {
        try check()
        let versions = Set(columns.values.map(\.dataVersion))
        guard versions.count == 1, let version = versions.first, version > 0, version <= Int32.max else {
            throw WorldError.invalid("Copied columns must have one known DataVersion; version conversion is not supported")
        }
        let roots: [NBT]
        if let selected {
            let point = try EntityTree.block(selected.data)
            guard
                let current = columns[selected.containerColumn ?? point.column]?.entities.first(where: {
                    if let identity = EntityIdentity(selected.data) { return EntityIdentity($0.data) == identity }
                    return $0 == selected
                })
            else { throw WorldError.invalid("The selected entity is no longer here; select it again") }
            roots = [current.data]
        } else {
            roots = try columns.keys.sorted().flatMap { address in
                try check()
                return try EntityTree.roots(columns[address]!.entities).filter { node in
                    try check()
                    if includingExternalEntities { return true }
                    let point = try EntityTree.block(node)
                    return shape.contains(point, in: selection, thickness: thickness) && cells?.contains(point) != false
                }
            }
        }
        return (version, try EntityTree.translated(roots, by: -selection.lower.vector, dataVersion: version, scope: selected == nil ? .structure : .entity))
    }
}
