import WorldModel

package enum JavaRailConnections {
    package static let kinds: Set<String> = ["minecraft:rail", "minecraft:powered_rail", "minecraft:detector_rail", "minecraft:activator_rail"]
    private struct Node {
        let point: BlockPosition
        let block: BlockState
        var connections: [BlockPosition]
        var straight: Bool { block.name != "minecraft:rail" }
        func connects(to point: BlockPosition) -> Bool { connections.contains { $0.x == point.x && $0.z == point.z } }
    }
    private static func connections(_ shape: String, at point: BlockPosition) -> [BlockPosition] {
        let offsets: [SIMD3<Int>]
        switch shape {
        case "east_west": offsets = [SIMD3(-1, 0, 0), SIMD3(1, 0, 0)]
        case "ascending_east": offsets = [SIMD3(-1, 0, 0), SIMD3(1, 1, 0)]
        case "ascending_west": offsets = [SIMD3(-1, 1, 0), SIMD3(1, 0, 0)]
        case "ascending_north": offsets = [SIMD3(0, 1, -1), SIMD3(0, 0, 1)]
        case "ascending_south": offsets = [SIMD3(0, 0, -1), SIMD3(0, 1, 1)]
        case "south_east": offsets = [SIMD3(0, 0, 1), SIMD3(1, 0, 0)]
        case "south_west": offsets = [SIMD3(0, 0, 1), SIMD3(-1, 0, 0)]
        case "north_west": offsets = [SIMD3(0, 0, -1), SIMD3(-1, 0, 0)]
        case "north_east": offsets = [SIMD3(0, 0, -1), SIMD3(1, 0, 0)]
        default: offsets = [SIMD3(0, 0, -1), SIMD3(0, 0, 1)]
        }
        return offsets.map { point + $0 }
    }
    private static func shape(north: Bool, east: Bool, south: Bool, west: Bool, straight: Bool, initial: String?, powered: Bool) -> String {
        let ns = north || south
        let ew = east || west
        var result: String?
        if ns && !ew { result = "north_south" }
        if ew && (initial == nil || !ns) { result = "east_west" }
        if !straight {
            if south && east && !north && !west { result = "south_east" }
            if south && west && !north && !east { result = "south_west" }
            if north && west && !south && !east { result = "north_west" }
            if north && east && !south && !west { result = "north_east" }
        }
        if result == nil, let initial {
            if ns && ew { result = initial } else if ns { result = "north_south" } else if ew { result = "east_west" }
            if !straight {
                if powered {
                    if south && east { result = "south_east" }
                    if south && west { result = "south_west" }
                    if north && east { result = "north_east" }
                    if north && west { result = "north_west" }
                } else {
                    if north && west { result = "north_west" }
                    if north && east { result = "north_east" }
                    if south && west { result = "south_west" }
                    if south && east { result = "south_east" }
                }
            }
        }
        return result ?? initial ?? "north_south"
    }
    package static func updates(
        _ block: BlockState, at point: BlockPosition, dataVersion: Int, placing: Bool = true, powered: () throws -> Bool,
        neighbour: (BlockPosition) throws -> BlockState
    ) throws -> [BlockPosition: BlockState] {
        let initial = try JavaCircuitConnections.properties(block, dataVersion: dataVersion)["shape"]
        guard kinds.contains(block.name), let initial else { throw WorldError.invalid("Automatic rail shapes need a verified rail") }
        var updates: [BlockPosition: BlockState] = [:]
        func state(_ point: BlockPosition) throws -> BlockState { try updates[point] ?? neighbour(point) }
        func node(_ point: BlockPosition, state: BlockState) throws -> Node? {
            let properties = try JavaCircuitConnections.properties(state, dataVersion: dataVersion)
            guard kinds.contains(state.name), let shape = properties["shape"] else { return nil }
            return Node(point: point, block: state, connections: connections(shape, at: point))
        }
        func rail(_ point: BlockPosition) throws -> Node? {
            for position in [point, point + BlockDirection.up.vector, point + BlockDirection.down.vector] {
                if let result = try node(position, state: state(position)) { return result }
            }
            return nil
        }
        if !placing {
            guard block.name == "minecraft:rail" else { return [:] }
            var count = 0
            for side in BlockDirection.horizontal {
                if try rail(point + side.vector) != nil { count += 1 }
            }
            guard count == 3 else { return [:] }
        }
        func soft(_ node: Node) throws -> Node {
            var result = node
            result.connections = try node.connections.compactMap {
                guard let other = try rail($0), other.connects(to: node.point) else { return nil }
                return other.point
            }
            return result
        }
        func raised(_ shape: String, at point: BlockPosition) throws -> String {
            var result = shape
            func above(_ side: BlockDirection) throws -> Bool {
                let block = try state(point + side.vector + BlockDirection.up.vector)
                _ = try JavaCircuitConnections.properties(block, dataVersion: dataVersion)
                return kinds.contains(block.name)
            }
            if shape == "north_south" {
                if try above(.north) { result = "ascending_north" }
                if try above(.south) { result = "ascending_south" }
            } else if shape == "east_west" {
                if try above(.east) { result = "ascending_east" }
                if try above(.west) { result = "ascending_west" }
            }
            return result
        }
        func save(_ node: Node, shape: String) {
            var properties = node.block.properties
            properties["shape"] = shape
            updates[node.point] = BlockState(name: node.block.name, properties: properties)
        }
        let target = Node(point: point, block: block, connections: connections(initial, at: point))
        var eligible = Set<BlockDirection>()
        for side in BlockDirection.horizontal {
            if let other = try rail(point + side.vector) {
                let known = try soft(other)
                if known.connects(to: point) || known.connections.count != 2 { eligible.insert(side) }
            }
        }
        func selected(_ power: Bool) -> String {
            shape(
                north: eligible.contains(.north), east: eligible.contains(.east), south: eligible.contains(.south), west: eligible.contains(.west),
                straight: target.straight, initial: initial, powered: power)
        }
        let off = selected(false)
        let on = selected(true)
        let selected = try raised(off == on ? off : (try powered() ? on : off), at: point)
        guard placing || selected != initial else { return [:] }
        save(target, shape: selected)
        let placed = Node(point: point, block: updates[point]!, connections: connections(selected, at: point))
        for endpoint in placed.connections {
            guard let other = try rail(endpoint) else { continue }
            var known = try soft(other)
            guard known.connects(to: point) || known.connections.count != 2 else { continue }
            known.connections.append(point)
            let connected = shape(
                north: known.connects(to: known.point + BlockDirection.north.vector), east: known.connects(to: known.point + BlockDirection.east.vector),
                south: known.connects(to: known.point + BlockDirection.south.vector), west: known.connects(to: known.point + BlockDirection.west.vector),
                straight: known.straight, initial: nil, powered: false)
            save(known, shape: try raised(connected, at: known.point))
        }
        return updates
    }
}
