import Formats
import Foundation
import WorldModel

package enum HorizontalConnections {
    package struct Update: Sendable {
        package let edits: [RegionEdit]
        package let blocks: Set<BlockPosition>
        package let dependencies: Set<ColumnAddress>
        package var dependencyPages: [ColumnAddress: Set<Int>] = [:]
    }
    package static let candidateLimit = 65_536
    private static let sides = BlockDirection.horizontal

    package static func columns(changed: [ColumnAddress: [Int: Data]], bounds: BlockSelection?, check: @Sendable () throws -> Void = {}) throws -> Set<
        ColumnAddress
    > {
        try check()
        var result = Set(changed.keys)
        try cells(changed, check: check) { point in
            for x in [-4, 0, 4] {
                for z in [-4, 0, 4] {
                    let address = (point + SIMD3(x, 0, z)).column
                    if let bounds,
                        address.x * 16 > bounds.upper.x || address.x * 16 + 15 < bounds.lower.x
                            || address.z * 16 > bounds.upper.z || address.z * 16 + 15 < bounds.lower.z
                    {
                        continue
                    }
                    result.insert(address)
                }
            }
        }
        return result
    }

    package static func corrections(
        in columns: [ColumnAddress: ChunkColumn], before: [ColumnAddress: ChunkColumn], changed: [ColumnAddress: [Int: Data]], edits: [RegionEdit],
        bounds: BlockSelection?, allowsUnverifiedChests: Bool = false, check: @Sendable () throws -> Void = {}
    ) throws -> Update {
        try check()
        var updates: [ColumnAddress: [BlockPosition: BlockState]] = [:]
        var dependencies = Set<ColumnAddress>()
        var shaped = Set<BlockPosition>()
        let plantUpdate = try PlantSupports.updates(in: columns, before: before, changed: changed, bounds: bounds, limit: candidateLimit, check: check)
        let changedPlants = Set(plantUpdate.states.keys)
        dependencies.formUnion(plantUpdate.dependencies)
        var connectionMasks = changed
        for point in changedPlants {
            try check()
            updates[point.column, default: [:]][point] = plantUpdate.states[point]!
            dependencies.insert(point.column)
            connectionMasks[point.column, default: [:]][point.section, default: Data(repeating: 0, count: 512)][point.index >> 3] |= 1 << (point.index & 7)
        }
        func state(_ point: BlockPosition) -> BlockState? {
            if bounds?.contains(point) == false { return .air }
            if let updated = updates[point.column]?[point] { return updated }
            guard let column = columns[point.column], column.isFullyGenerated else { return nil }
            let value = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
            return value.isOmitted ? nil : value
        }
        func wasChanged(_ point: BlockPosition) -> Bool {
            if shaped.contains(point) { return true }
            return connectionMasks[point.column]?[point.section].map { $0[point.index >> 3] & (1 << (point.index & 7)) != 0 } ?? false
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
        var hasConnections = false
        var hasStairs = false
        var hasCircuits = false
        var hasChests = false
        for column in columns.values {
            for section in column.sections.values {
                try check()
                if !hasConnections { hasConnections = try section.palette.contains { try JavaHorizontalConnections.isConnectable($0) } }
                if !hasStairs { hasStairs = try section.palette.contains { try JavaHorizontalConnections.isStair($0) } }
                if !hasCircuits {
                    hasCircuits = section.palette.contains { $0.name == "minecraft:redstone_wire" || JavaRailConnections.kinds.contains($0.name) }
                }
                if !hasChests { hasChests = section.palette.contains { JavaChestConnections.kinds.contains($0.name) } }
            }
        }
        guard hasConnections || hasStairs || hasCircuits || hasChests || !changedPlants.isEmpty else {
            return Update(edits: [], blocks: [], dependencies: dependencies, dependencyPages: plantUpdate.pages)
        }
        var stairs = Set<BlockPosition>()
        if hasStairs {
            try cells(connectionMasks, check: check) { point in
                for candidate in [point] + sides.map({ point + $0.vector }) {
                    guard bounds?.contains(candidate) != false, let value = state(candidate), try JavaHorizontalConnections.isStair(value) else { continue }
                    stairs.insert(candidate)
                    guard stairs.count + plantUpdate.candidates <= candidateLimit else {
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
                source.pattern?.entry(at: point, in: source.selection).fixedConnections.contains("shape") == true
            {
                continue
            }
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
        var chests = Set<BlockPosition>()
        if hasChests {
            var placed = Set<BlockPosition>()
            var fixed = Set<BlockPosition>()
            try cells(connectionMasks, check: check) { point in
                for candidate in [point] + sides.map({ point + $0.vector }) {
                    guard bounds?.contains(candidate) != false, let value = state(candidate), JavaChestConnections.kinds.contains(value.name),
                        let column = columns[candidate.column]
                    else { continue }
                    if allowsUnverifiedChests, !JavaChestConnections.isVerified(dataVersion: column.dataVersion) { continue }
                    chests.insert(candidate)
                    guard chests.count + stairs.count + plantUpdate.candidates <= candidateLimit else {
                        throw WorldError.invalid("Automatic block connections cover up to \(candidateLimit.formatted()) blocks. Use a smaller stroke")
                    }
                    if let source = stroke(at: candidate, state: value, column: column) {
                        if wasChanged(candidate) { placed.insert(candidate) }
                        if source.pattern?.entry(at: candidate, in: source.selection).fixedConnections.contains("type") == true { fixed.insert(candidate) }
                    }
                }
            }
            let corrected = try ChestConnections.updates(
                candidates: chests, placed: placed, fixed: fixed,
                dataVersion: { columns[$0.column]!.dataVersion }, changed: wasChanged,
                previous: { point in
                    before[point.column].map { column in
                        column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
                    }
                },
                neighbour: { point in
                    guard let value = state(point) else {
                        throw WorldError.invalid("Chest connections need the known neighbour at \(point.x), \(point.y), \(point.z). No blocks were changed")
                    }
                    if bounds?.contains(point) != false { dependencies.insert(point.column) }
                    return value
                }, check: check)
            for (point, value) in corrected {
                guard let original = state(point), let column = columns[point.column] else { continue }
                if try store(value, original: original, at: point, column: column) { shaped.insert(point) }
            }
        }
        var candidates = Set<BlockPosition>()
        func insert(_ point: BlockPosition, wallOnly: Bool = false) throws {
            guard bounds?.contains(point) != false, let value = state(point),
                try wallOnly ? JavaHorizontalConnections.isWall(value) : JavaHorizontalConnections.isConnectable(value)
            else { return }
            candidates.insert(point)
            guard candidates.count + stairs.count + chests.count + plantUpdate.candidates <= candidateLimit else {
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
        var height = heights.first
        var nextHeight = 0
        while let y = height {
            for point in (pending.removeValue(forKey: y) ?? []).sorted(by: { ($0.x, $0.z) < ($1.x, $1.z) }) {
                try check()
                guard let original = state(point), let column = columns[point.column] else { continue }
                let wall = try JavaHorizontalConnections.isWall(original)
                dependencies.insert(point.column)
                let changedHere = wasChanged(point)
                let source = stroke(at: point, state: original, column: column)
                let fixed: Set<String>
                if let source { fixed = source.pattern?.entry(at: point, in: source.selection).fixedConnections ?? [] } else { fixed = [] }
                var properties = original.properties
                var connections = Set(sides.filter { original.properties[$0.rawValue].map { $0 != "none" } ?? false })
                for side in sides where !fixed.contains(side.rawValue) {
                    let name = side.rawValue
                    let offset = side.vector
                    guard source != nil || changedHere || wasChanged(point + offset) else { continue }
                    guard let neighbour = state(point + offset) else {
                        throw WorldError.invalid(
                            "Block connections need the known neighbour at \(point.x + offset.x), \(point.y), \(point.z + offset.z). No blocks were changed")
                    }
                    if bounds?.contains(point + offset) != false { dependencies.insert((point + offset).column) }
                    let connected = try JavaHorizontalConnections.connects(original, to: neighbour, direction: side, dataVersion: column.dataVersion)
                    if wall {
                        if connected { connections.insert(side) } else { connections.remove(side) }
                    } else {
                        properties[name] = connected ? "true" : "false"
                    }
                }
                let updated: BlockState
                if wall {
                    let above = point + BlockDirection.up.vector
                    let needsCap = !fixed.isSuperset(of: sides.map(\.rawValue) + ["up"])
                    guard let value = needsCap ? state(above) : BlockState.air else {
                        throw WorldError.invalid("Wall connections need the known block above at \(above.x), \(above.y), \(above.z). No blocks were changed")
                    }
                    if needsCap && bounds?.contains(above) != false { dependencies.insert(above.column) }
                    updated = try JavaHorizontalConnections.wallState(
                        original, above: value, connections: connections, preserving: fixed, dataVersion: column.dataVersion)
                } else {
                    updated = BlockState(name: original.name, properties: properties)
                }
                guard try store(updated, original: original, at: point, column: column) else { continue }
                let below = point + BlockDirection.down.vector
                let count = candidates.count
                try insert(below, wallOnly: true)
                if candidates.count > count { pending[below.y, default: []].insert(below) }
            }
            while nextHeight < heights.count && heights[nextHeight] >= y { nextHeight += 1 }
            height = pending[y - 1] != nil ? y - 1 : (nextHeight < heights.count ? heights[nextHeight] : nil)
        }
        var circuits = Set<BlockPosition>()
        if hasCircuits {
            func insertCircuit(_ point: BlockPosition, rails: Bool) throws {
                guard bounds?.contains(point) != false, let value = state(point),
                    value.name == "minecraft:redstone_wire" || rails && JavaRailConnections.kinds.contains(value.name)
                else { return }
                circuits.insert(point)
                guard circuits.count + candidates.count + stairs.count + chests.count + plantUpdate.candidates <= candidateLimit else {
                    throw WorldError.invalid("Automatic block connections cover up to \(candidateLimit.formatted()) blocks. Use a smaller stroke")
                }
            }
            func seed(_ point: BlockPosition, rails: Bool) throws {
                try insertCircuit(point, rails: rails)
                try insertCircuit(point + BlockDirection.down.vector, rails: rails)
                for side in sides { for y in -1...1 { try insertCircuit(point + side.vector + SIMD3(0, y, 0), rails: rails) } }
            }
            try cells(connectionMasks, check: check) { try seed($0, rails: true) }
            for point in shaped.union(updates.values.flatMap(\.keys)) { try seed(point, rails: false) }
            func read(_ point: BlockPosition) throws -> BlockState {
                try check()
                guard let value = state(point) else {
                    throw WorldError.invalid("Circuit connections need the known block at \(point.x), \(point.y), \(point.z). No blocks were changed")
                }
                if bounds?.contains(point) != false { dependencies.insert(point.column) }
                return value
            }
            func fixed(_ point: BlockPosition, _ value: BlockState, _ column: ChunkColumn) -> Set<String> {
                guard let source = stroke(at: point, state: value, column: column) else { return [] }
                return source.pattern?.entry(at: point, in: source.selection).fixedConnections ?? []
            }
            let ordered = circuits.sorted {
                if wasChanged($0) != wasChanged($1) { return wasChanged($0) }
                return ($0.x, $0.z, $0.y) < ($1.x, $1.z, $1.y)
            }
            for point in ordered {
                try check()
                guard let original = state(point), original.name == "minecraft:redstone_wire", let column = columns[point.column] else { continue }
                dependencies.insert(point.column)
                let updated = try JavaCircuitConnections.wire(
                    original, at: point, preserving: fixed(point, original, column), dataVersion: column.dataVersion, neighbour: read)
                _ = try store(updated, original: original, at: point, column: column)
            }
            for point in ordered {
                try check()
                guard let original = state(point), JavaRailConnections.kinds.contains(original.name), let column = columns[point.column] else { continue }
                dependencies.insert(point.column)
                guard !fixed(point, original, column).contains("shape") else { continue }
                let placing = wasChanged(point)
                if !placing {
                    guard original.name == "minecraft:rail" else { continue }
                    var signalChanged = false
                    for side in BlockDirection.allCases {
                        let next = point + side.vector
                        guard wasChanged(next) else { continue }
                        let old = before[next.column]?.sections[next.section]?.state(next.x & 15, next.y & 15, next.z & 15) ?? .air
                        if try JavaCircuitConnections.isSignalSource(old, dataVersion: column.dataVersion) {
                            signalChanged = true
                            break
                        }
                    }
                    guard signalChanged else { continue }
                }
                let corrected = try JavaRailConnections.updates(
                    original, at: point, dataVersion: column.dataVersion,
                    placing: placing,
                    powered: {
                        try JavaCircuitConnections.hasSignal(at: point, dataVersion: column.dataVersion, neighbour: read)
                    }, neighbour: read)
                for (position, value) in corrected {
                    guard let before = state(position), let owner = columns[position.column], !fixed(position, before, owner).contains("shape") else {
                        continue
                    }
                    circuits.insert(position)
                    guard circuits.count + candidates.count + stairs.count + chests.count + plantUpdate.candidates <= candidateLimit else {
                        throw WorldError.invalid("Automatic block connections cover up to \(candidateLimit.formatted()) blocks. Use a smaller stroke")
                    }
                    _ = try store(value, original: before, at: position, column: owner)
                }
            }
        }
        let edits = updates.keys.sorted().map { address in
            let values = updates[address]!
            let points = Array(values.keys)
            let first = points[0]
            let selection = points.dropFirst().reduce(BlockSelection(first, first)) { $0.union(BlockSelection($1, $1)) }
            var pattern = BlockPattern(entries: [.init(state: values[first]!, weight: 1)], seed: 0)
            pattern.overrides = values.mapValues { .init(state: $0, weight: 1) }
            return RegionEdit(selection: selection, state: values[first]!, pattern: pattern, cells: Set(points))
        }
        return Update(
            edits: edits, blocks: candidates.union(stairs).union(circuits).union(chests).union(changedPlants),
            dependencies: dependencies, dependencyPages: plantUpdate.pages)
    }

    static func cells(
        _ changed: [ColumnAddress: [Int: Data]], check: @Sendable () throws -> Void,
        visit: (BlockPosition) throws -> Void
    ) throws {
        for (address, sections) in changed {
            for (y, mask) in sections {
                try check()
                guard mask.count == 512 else { throw WorldError.invalid("Invalid block neighbour update mask") }
                for byte in mask.indices where mask[byte] != 0 {
                    if byte & 31 == 0 { try check() }
                    for bit in 0..<8 where mask[byte] & (1 << bit) != 0 {
                        let cell = byte * 8 + bit
                        try visit(BlockPosition(x: address.x * 16 + (cell & 15), y: y * 16 + (cell >> 8), z: address.z * 16 + ((cell >> 4) & 15)))
                    }
                }
            }
        }
    }
}
