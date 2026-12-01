import Foundation
import Minecraft
import WorldModel

package struct JigsawAssembly: Codable, Equatable, Sendable {
    package struct Rendered: Codable, Equatable, Sendable {
        package let id: String
        package let template: Data
        package let instances: [Instance]
        package let sourceDimensions: [String: [Int]]
        package let sourceFingerprints: [String: String]

        package init(template: Data, instances: [Instance], sourceDimensions: [String: [Int]], sourceFingerprints: [String: String]) {
            id = UUID().uuidString
            self.template = template
            self.instances = instances
            self.sourceDimensions = sourceDimensions
            self.sourceFingerprints = sourceFingerprints
        }
    }

    package struct Instance: Codable, Equatable, Sendable, Identifiable {
        package var id: String
        package var part: String
        package var position: BlockPosition
        package var turns: Int

        package init(id: String = UUID().uuidString, part: String, position: BlockPosition, turns: Int = 0) {
            self.id = id
            self.part = part
            self.position = position
            self.turns = turns
        }

        package func vector(_ point: BlockPosition) -> BlockPosition {
            let x = BlockDirection.east.rotatedY(turns).vector
            let z = BlockDirection.south.rotatedY(turns).vector
            return BlockPosition(x: x.x * point.x + z.x * point.z, y: point.y, z: x.z * point.x + z.z * point.z)
        }

        package func world(_ point: BlockPosition) -> BlockPosition {
            let value = vector(point)
            return BlockPosition(x: position.x + value.x, y: position.y + value.y, z: position.z + value.z)
        }

        package func bounds(in project: JigsawProject, dimensions: [Int]? = nil) -> BlockSelection? {
            guard let size = dimensions ?? project.parts.first(where: { $0.id == self.part })?.dimensions,
                size.count == 3, size.allSatisfy({ (1...128).contains($0) })
            else { return nil }
            let last = world(BlockPosition(x: size[0] - 1, y: size[1] - 1, z: size[2] - 1))
            return BlockSelection(position, last)
        }
    }

    package struct Connection: Codable, Equatable, Sendable, Identifiable {
        package var id: String
        package var from: String
        package var fromPoint: BlockPosition
        package var to: String
        package var toPoint: BlockPosition

        package init(id: String = UUID().uuidString, from: String, fromPoint: BlockPosition, to: String, toPoint: BlockPosition) {
            self.id = id
            self.from = from
            self.fromPoint = fromPoint
            self.to = to
            self.toPoint = toPoint
        }
    }

    package var instances: [Instance]
    package var connections: [Connection]
    package var sourceFingerprints: [String: String]
    package var seed: Int64?
    package var runtime: String?
    package var customized: Bool
    package var rendered: Rendered?
    package var sourceDimensions: [String: [Int]]?

    package init(
        instances: [Instance], connections: [Connection] = [], sourceFingerprints: [String: String],
        seed: Int64? = nil, runtime: String? = nil, customized: Bool = false
    ) {
        self.instances = instances
        self.connections = connections
        self.sourceFingerprints = sourceFingerprints
        self.seed = seed
        self.runtime = runtime
        self.customized = customized
    }

    package func isCurrent(in project: JigsawProject) -> Bool {
        let parts = Dictionary(uniqueKeysWithValues: project.parts.map { ($0.id, $0.fingerprint) })
        return instances.allSatisfy { sourceFingerprints[$0.part] == parts[$0.part] && parts[$0.part] != nil }
    }

    package func bounds(in project: JigsawProject) throws -> BlockSelection {
        guard let instance = instances.first, let first = bounds(of: instance, in: project) else {
            throw WorldError.invalid("The assembly has no available parts")
        }
        var low = first.lower
        var high = first.upper
        for instance in instances {
            guard let bounds = bounds(of: instance, in: project) else { throw WorldError.invalid("Missing assembly source: " + instance.part) }
            low = BlockPosition(x: min(low.x, bounds.lower.x), y: min(low.y, bounds.lower.y), z: min(low.z, bounds.lower.z))
            high = BlockPosition(x: max(high.x, bounds.upper.x), y: max(high.y, bounds.upper.y), z: max(high.z, bounds.upper.z))
        }
        let size = SIMD3(high.x - low.x + 1, high.y - low.y + 1, high.z - low.z + 1)
        guard WorldLimits.contains(x: low.x, y: low.y, z: low.z), WorldLimits.contains(x: high.x, y: high.y, z: high.z) else {
            throw WorldError.invalid("The assembly extends outside Minecraft coordinates")
        }
        guard max(size.x, size.y, size.z) <= 1024, size.x * size.y * size.z <= 16 << 20 else {
            throw WorldError.invalid("The assembly exceeds its 1024-block span or 16-million-cell preview budget")
        }
        return BlockSelection(low, high)
    }

    package func bounds(of instance: Instance, in project: JigsawProject) -> BlockSelection? {
        instance.bounds(in: project, dimensions: sourceDimensions?[instance.part])
    }

    package func verified(in project: JigsawProject) throws {
        try verifyLayout(in: project)
        if let sourceDimensions {
            for (id, dimensions) in sourceDimensions {
                let expected =
                    rendered.flatMap { saved in
                        saved.sourceFingerprints[id] == sourceFingerprints[id] ? saved.sourceDimensions[id] : nil
                    } ?? project.parts.first(where: { $0.id == id })?.dimensions
                guard dimensions == expected else { throw WorldError.invalid("The assembly source dimensions do not match its templates") }
            }
        }
        if let rendered {
            guard !rendered.id.isEmpty, rendered.id.utf8.count <= 128 else { throw WorldError.invalid("Invalid rendered assembly identity") }
            var baseline = Self(instances: rendered.instances, sourceFingerprints: rendered.sourceFingerprints)
            baseline.sourceDimensions = rendered.sourceDimensions
            guard rendered.instances.allSatisfy({ rendered.sourceDimensions[$0.part] != nil }) else {
                throw WorldError.invalid("The saved assembly is missing its source dimensions")
            }
            try baseline.verifyLayout(in: project)
        }
    }

    private func verifyLayout(in project: JigsawProject) throws {
        guard !instances.isEmpty, instances.count <= 1024, connections.count <= 10_000,
            (rendered?.template.count ?? 0) <= 8 << 20, (sourceDimensions?.count ?? 0) <= 256,
            Set(instances.map(\.id)).count == instances.count, Set(connections.map(\.id)).count == connections.count,
            sourceFingerprints.count <= 256,
            instances.allSatisfy({
                !$0.id.isEmpty && $0.id.utf8.count <= 128 && (0..<4).contains($0.turns)
                    && WorldLimits.contains(x: $0.position.x, y: $0.position.y, z: $0.position.z)
            })
        else { throw WorldError.invalid("Invalid or oversized assembly") }
        _ = try bounds(in: project)
        guard instances.allSatisfy({ instance in project.parts.contains { $0.id == instance.part } }) else {
            throw WorldError.invalid("The assembly refers to an unavailable source")
        }
        if let sourceDimensions {
            guard sourceDimensions.values.allSatisfy({ $0.count == 3 && $0.allSatisfy { (1...128).contains($0) } }) else {
                throw WorldError.invalid("The assembly has invalid source dimensions")
            }
        }
        let lookup = Dictionary(uniqueKeysWithValues: instances.map { ($0.id, $0) })
        for connection in connections {
            guard connection.id.utf8.count <= 128, connection.from != connection.to,
                lookup[connection.from] != nil, lookup[connection.to] != nil,
                [connection.fromPoint, connection.toPoint].allSatisfy({ (0..<128).contains($0.x) && (0..<128).contains($0.y) && (0..<128).contains($0.z) })
            else { throw WorldError.invalid("An assembly connection refers to an unavailable part or connector") }
        }
    }

    package func endpoints(_ connection: Connection) -> (BlockPosition, BlockPosition)? {
        guard let from = instances.first(where: { $0.id == connection.from }), let to = instances.first(where: { $0.id == connection.to }) else { return nil }
        return (from.world(connection.fromPoint), to.world(connection.toPoint))
    }

    package func joined(_ connection: Connection) -> Bool {
        guard let (a, b) = endpoints(connection) else { return false }
        return abs(a.x - b.x) + abs(a.y - b.y) + abs(a.z - b.z) == 1
    }

    package func joined(_ connection: Connection, in project: JigsawProject) -> Bool {
        guard joined(connection), let from = instances.first(where: { $0.id == connection.from }),
            let to = instances.first(where: { $0.id == connection.to }),
            let a = project.parts.first(where: { $0.id == from.part })?.connectors.first(where: { $0.point == connection.fromPoint }),
            let b = project.parts.first(where: { $0.id == to.part })?.connectors.first(where: { $0.point == connection.toPoint })
        else { return false }
        func rotated(_ value: SIMD3<Double>, by instance: Instance) -> BlockPosition {
            instance.vector(BlockPosition(x: Int(value.x), y: Int(value.y), z: Int(value.z)))
        }
        let front = rotated(a.front, by: from)
        guard let (start, end) = endpoints(connection), start + front == end, front == .zero - rotated(b.front, by: to) else { return false }
        let topMatches = rotated(a.top, by: from) == rotated(b.top, by: to)
        return a.pool != "minecraft:empty" && a.target == b.name && (a.joint == "rollable" || topMatches)
            || b.pool != "minecraft:empty" && b.target == a.name && (b.joint == "rollable" || topMatches)
    }

    package struct PartBounds: Sendable {
        package let instance: Instance
        package let bounds: BlockSelection
    }

    package func partBounds(in project: JigsawProject) -> [PartBounds] {
        instances.compactMap { instance in bounds(of: instance, in: project).map { PartBounds(instance: instance, bounds: $0) } }
    }

    package func pick(origin: SIMD3<Double>, direction: SIMD3<Double>, in project: JigsawProject) -> String? {
        Self.pick(origin: origin, direction: direction, parts: partBounds(in: project))
    }

    package static func pick(origin: SIMD3<Double>, direction: SIMD3<Double>, parts: [PartBounds]) -> String? {
        var nearest = Double.infinity
        var picked: String?
        for part in parts {
            let bounds = part.bounds
            let low = SIMD3(Double(bounds.lower.x), Double(bounds.lower.y), Double(bounds.lower.z))
            let high = SIMD3(Double(bounds.upper.x + 1), Double(bounds.upper.y + 1), Double(bounds.upper.z + 1))
            var enter = 0.0
            var leave = Double.infinity
            for axis in 0..<3 {
                if abs(direction[axis]) < 1e-10 {
                    if origin[axis] < low[axis] || origin[axis] > high[axis] { leave = -1 }
                } else {
                    let a = (low[axis] - origin[axis]) / direction[axis]
                    let b = (high[axis] - origin[axis]) / direction[axis]
                    enter = max(enter, min(a, b))
                    leave = min(leave, max(a, b))
                }
            }
            if enter <= leave, enter < nearest {
                nearest = enter
                picked = part.instance.id
            }
        }
        return picked
    }
}
