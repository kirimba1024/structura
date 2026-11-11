import Formats
import WorldModel

package enum ChestConnections {
    package static func updates(
        candidates: Set<BlockPosition>, placed: Set<BlockPosition>, fixed: Set<BlockPosition>,
        dataVersion: (BlockPosition) -> Int, changed: (BlockPosition) -> Bool, previous: (BlockPosition) -> BlockState? = { _ in nil },
        neighbour: (BlockPosition) throws -> BlockState,
        check: @Sendable () throws -> Void = {}
    ) throws -> [BlockPosition: BlockState] {
        var result: [BlockPosition: BlockState] = [:]
        func read(_ point: BlockPosition) throws -> BlockState { try result[point] ?? neighbour(point) }
        func store(_ value: BlockState, at point: BlockPosition) throws {
            if try read(point) != value { result[point] = value }
        }
        let ordered = candidates.sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }
        for point in ordered where placed.contains(point) && !fixed.contains(point) && result[point] == nil {
            try check()
            let original = try read(point)
            let version = dataVersion(point)
            let value = try JavaChestConnections.placement(original, replacing: previous(point), dataVersion: version) { direction in
                let next = point + direction.vector
                let state = try read(next)
                return fixed.contains(next) ? .air : state
            }
            try store(value, at: point)
            if value.properties["type"] != "single" {
                let direction = try JavaChestConnections.connectedDirection(value, dataVersion: version)
                let partner = point + direction.vector
                let updated = try JavaChestConnections.reconciled(
                    read(partner), direction: direction.opposite, neighbour: value, dataVersion: dataVersion(partner))
                try store(updated, at: partner)
            }
        }
        var pending = ordered
        var queued = candidates
        var cursor = 0
        while cursor < pending.count {
            try check()
            let point = pending[cursor]
            cursor += 1
            queued.remove(point)
            guard !fixed.contains(point) else { continue }
            let original = try read(point)
            var value = original
            for direction in BlockDirection.horizontal {
                let next = point + direction.vector
                guard changed(next) || result[next] != nil else { continue }
                value = try JavaChestConnections.reconciled(value, direction: direction, neighbour: read(next), dataVersion: dataVersion(point))
            }
            if value != original {
                try store(value, at: point)
                for direction in BlockDirection.horizontal {
                    let next = point + direction.vector
                    if candidates.contains(next), queued.insert(next).inserted { pending.append(next) }
                }
                guard pending.count <= candidates.count * 8 else { throw WorldError.invalid("Chest connections did not settle. No blocks were changed") }
            }
        }
        return result
    }
}
