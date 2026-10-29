import Formats
import WorldModel
import Foundation

package enum HorizontalConnections {
    package struct Update: Sendable {
        package let edits: [RegionEdit]
        package let blocks: Set<BlockPosition>
        package let dependencies: Set<ColumnAddress>
    }
    package static let candidateLimit = 65_536
    private static let sides = BlockDirection.horizontal

    package static func columns(changed: [ColumnAddress: [Int: Data]], bounds: BlockSelection?, check: @Sendable () throws -> Void = {}) throws -> Set<ColumnAddress> {
        try check()
        var result = Set(changed.keys)
        try cells(changed, check: check) { point in
            let x = point.x & 15, z = point.z & 15
            var offsets = [SIMD3<Int>]()
            if x < 2 { offsets += [SIMD3(-1, 0, 0), SIMD3(-2, 0, 0)] }
            if x > 13 { offsets += [SIMD3(1, 0, 0), SIMD3(2, 0, 0)] }
            if z < 2 { offsets += [SIMD3(0, 0, -1), SIMD3(0, 0, -2)] }
            if z > 13 { offsets += [SIMD3(0, 0, 1), SIMD3(0, 0, 2)] }
            if (x == 0 || x == 15) && (z == 0 || z == 15) { offsets.append(SIMD3(x == 0 ? -1 : 1, 0, z == 0 ? -1 : 1)) }
            for offset in offsets {
                let next = point + offset
                if bounds?.contains(next) != false { result.insert(next.column) }
            }
        }
        return result
    }

    package static func corrections(in columns: [ColumnAddress: ChunkColumn], changed: [ColumnAddress: [Int: Data]], edits: [RegionEdit],
        bounds: BlockSelection?, check: @Sendable () throws -> Void = {}) throws -> Update {
        try check()
        var updates: [ColumnAddress: [BlockPosition: BlockState]] = [:], dependencies = Set<ColumnAddress>()
        var shaped = Set<BlockPosition>()
        func state(_ point: BlockPosition) -> BlockState? {
            if bounds?.contains(point) == false { return .air }
            if let updated = updates[point.column]?[point] { return updated }
            guard let column = columns[point.column], column.isFullyGenerated else { return nil }
            let value = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
            return value.isOmitted ? nil : value
        }
        func wasChanged(_ point: BlockPosition) -> Bool {
            if shaped.contains(point) { return true }
            return changed[point.column]?[point.section].map { $0[point.index >> 3] & (1 << (point.index & 7)) != 0 } ?? false
        }
        func stroke(at point: BlockPosition, state original: BlockState, column: ChunkColumn) -> RegionEdit? {
            let object = column.blockEntities.first { $0.position == point }
            return edits.reversed().first {
                $0.updatesConnections && $0.selection.contains(point) && $0.cells?.contains(point) != false
                    && $0.shape.contains(point, in: $0.selection, thickness: $0.thickness)
                    && (wasChanged(point) || ($0.matching == nil || $0.matching == original) && $0.predicate.matches(original, at: point, object: object))
            }
        }
        func store(_ updated: BlockState, original: BlockState, at point: BlockPosition, column: ChunkColumn) throws -> Bool {
            guard updated != original else { return false }
            let records = (column.quarantined ?? []).filter { $0.folder == "region" && $0.path.last != "Entities" }
            guard !records.contains(where: { $0.blockPosition == nil || $0.blockPosition == point }) else {
                throw WorldError.invalid("A quarantined block record may occupy this block. Review it in Issues before updating connections")
            }
            updates[point.column, default: [:]][point] = updated
            return true
        }
        var hasConnections = false, hasStairs = false
        for column in columns.values { for section in column.sections.values {
            try check()
            if !hasConnections { hasConnections = try section.palette.contains { try JavaHorizontalConnections.isConnectable($0) } }
            if !hasStairs { hasStairs = try section.palette.contains { try JavaHorizontalConnections.isStair($0) } }
        } }
        guard hasConnections || hasStairs else { return Update(edits: [], blocks: [], dependencies: []) }
        var stairs = Set<BlockPosition>()
        if hasStairs {
            try cells(changed, check: check) { point in
                for candidate in [point] + sides.map({ point + $0.vector }) {
                    guard bounds?.contains(candidate) != false, let value = state(candidate), try JavaHorizontalConnections.isStair(value) else { continue }
                    stairs.insert(candidate)
                    guard stairs.count <= candidateLimit else {
                        throw WorldError.invalid("Automatic block connections cover up to \(candidateLimit.formatted()) blocks. Use a smaller stroke")
                    }
                }
            }
        }
        for point in stairs.sorted(by: { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }) {
            try check()
            guard let original = state(point), let column = columns[point.column] else { continue }
            dependencies.insert(point.column)
            if let source = stroke(at: point, state: original, column: column),
                source.pattern?.entry(at: point, in: source.selection).fixedConnections.contains("shape") == true { continue }
            let updated = try JavaStairConnections.state(original, dataVersion: column.dataVersion) { direction in
                let neighbour = point + direction.vector
                guard let value = state(neighbour) else {
                    throw WorldError.invalid("Stair shapes need the known neighbour at \(neighbour.x), \(neighbour.y), \(neighbour.z). No blocks were changed")
                }
                if bounds?.contains(neighbour) != false { dependencies.insert(neighbour.column) }
                return value
            }
            if try store(updated, original: original, at: point, column: column) { shaped.insert(point) }
        }
        var candidates = Set<BlockPosition>()
        func insert(_ point: BlockPosition, wallOnly: Bool = false) throws {
            guard bounds?.contains(point) != false, let value = state(point),
                try wallOnly ? JavaHorizontalConnections.isWall(value) : JavaHorizontalConnections.isConnectable(value) else { return }
            candidates.insert(point)
            guard candidates.count + stairs.count <= candidateLimit else {
                throw WorldError.invalid("Automatic block connections cover up to \(candidateLimit.formatted()) blocks. Use a smaller stroke")
            }
        }
        func insertNeighbours(_ point: BlockPosition) throws {
            for candidate in [point] + sides.map({ point + $0.vector }) { try insert(candidate) }
            try insert(point + BlockDirection.down.vector, wallOnly: true)
        }
        if hasConnections {
            try cells(changed, check: check, visit: insertNeighbours)
            for point in shaped { try insertNeighbours(point) }
        }
        var pending = Dictionary(grouping: candidates, by: \.y).mapValues { Set($0) }
        let heights = pending.keys.sorted(by: >)
        var height = heights.first, nextHeight = 0
        while let y = height {
            for point in (pending.removeValue(forKey: y) ?? []).sorted(by: { ($0.x, $0.z) < ($1.x, $1.z) }) {
                try check()
                guard let original = state(point), let column = columns[point.column] else { continue }
                let wall = try JavaHorizontalConnections.isWall(original)
                dependencies.insert(point.column)
                let changedHere = wasChanged(point)
                let source = stroke(at: point, state: original, column: column)
                let fixed: Set<String>
                if let source { fixed = source.pattern?.entry(at: point, in: source.selection).fixedConnections ?? [] }
                else { fixed = [] }
                var properties = original.properties
                var connections = Set(sides.filter { original.properties[$0.rawValue].map { $0 != "none" } ?? false })
                for side in sides where !fixed.contains(side.rawValue) {
                    let name = side.rawValue, offset = side.vector
                    guard source != nil || changedHere || wasChanged(point + offset) else { continue }
                    guard let neighbour = state(point + offset) else {
                        throw WorldError.invalid("Block connections need the known neighbour at \(point.x + offset.x), \(point.y), \(point.z + offset.z). No blocks were changed")
                    }
                    if bounds?.contains(point + offset) != false { dependencies.insert((point + offset).column) }
                    let connected = try JavaHorizontalConnections.connects(original, to: neighbour, direction: side, dataVersion: column.dataVersion)
                    if wall {
                        if connected { connections.insert(side) } else { connections.remove(side) }
                    } else { properties[name] = connected ? "true" : "false" }
                }
                let updated: BlockState
                if wall {
                    let above = point + BlockDirection.up.vector
                    let needsCap = !fixed.isSuperset(of: sides.map(\.rawValue) + ["up"])
                    guard let value = needsCap ? state(above) : BlockState.air else {
                        throw WorldError.invalid("Wall connections need the known block above at \(above.x), \(above.y), \(above.z). No blocks were changed")
                    }
                    if needsCap && bounds?.contains(above) != false { dependencies.insert(above.column) }
                    updated = try JavaHorizontalConnections.wallState(original, above: value, connections: connections, preserving: fixed, dataVersion: column.dataVersion)
                } else { updated = BlockState(name: original.name, properties: properties) }
                guard try store(updated, original: original, at: point, column: column) else { continue }
                if wall {
                    let below = point + BlockDirection.down.vector
                    let count = candidates.count
                    try insert(below, wallOnly: true)
                    if candidates.count > count { pending[below.y, default: []].insert(below) }
                }
            }
            while nextHeight < heights.count && heights[nextHeight] >= y { nextHeight += 1 }
            height = pending[y - 1] != nil ? y - 1 : (nextHeight < heights.count ? heights[nextHeight] : nil)
        }
        let edits = updates.keys.sorted().map { address in
            let values = updates[address]!, points = Array(values.keys), first = points[0]
            let selection = points.dropFirst().reduce(BlockSelection(first, first)) { $0.union(BlockSelection($1, $1)) }
            var pattern = BlockPattern(entries: [.init(state: values[first]!, weight: 1)], seed: 0)
            pattern.overrides = values.mapValues { .init(state: $0, weight: 1) }
            return RegionEdit(selection: selection, state: values[first]!, pattern: pattern, cells: Set(points))
        }
        return Update(edits: edits, blocks: candidates.union(stairs), dependencies: dependencies)
    }

    private static func cells(_ changed: [ColumnAddress: [Int: Data]], check: @Sendable () throws -> Void,
        visit: (BlockPosition) throws -> Void) throws {
        for (address, sections) in changed { for (y, mask) in sections {
            try check()
            guard mask.count == 512 else { throw WorldError.invalid("Invalid block neighbour update mask") }
            for byte in mask.indices where mask[byte] != 0 {
                if byte & 31 == 0 { try check() }
                for bit in 0..<8 where mask[byte] & (1 << bit) != 0 {
                    let cell = byte * 8 + bit
                    try visit(BlockPosition(x: address.x * 16 + (cell & 15), y: y * 16 + (cell >> 8), z: address.z * 16 + ((cell >> 4) & 15)))
                }
            }
        } }
    }
}
