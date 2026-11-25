import Foundation
import Minecraft

package struct WorldEntity: Codable, Equatable, Sendable {
    package struct Vehicle: Codable, Equatable, Sendable {
        package let id: String
        package let yaw: Float
        package init(id: String, yaw: Float) {
            self.id = id
            self.yaw = yaw
        }
    }
    package let id: String
    package let position: SIMD3<Double>
    package let yaw: Float
    package let data: NBT
    package let containerColumn: ColumnAddress?
    package let vehicle: Vehicle?
    package let version: EntityVersion?
    package var dataVersion: Int? { version?.value }

    package func withVersion(_ version: EntityVersion?) -> Self {
        Self(id: id, position: position, yaw: yaw, data: data, containerColumn: containerColumn, vehicle: vehicle, version: version)
    }

    package func storageBounds(for selection: BlockSelection) -> BlockSelection {
        guard let column = containerColumn else { return selection }
        let point = BlockPosition(
            x: min(max(selection.lower.x, column.x * 16), column.x * 16 + 15), y: selection.lower.y,
            z: min(max(selection.lower.z, column.z * 16), column.z * 16 + 15))
        return selection.union(BlockSelection(point, point))
    }

    package var referenceIdentifier: String {
        guard id == "minecraft:item" else { return id }
        return (data["Item"] ?? data["item"])?["id"]?.text ?? id
    }

    @discardableResult package static func validateRoots(_ nodes: [NBT], dataVersion: Int? = nil) throws -> [Self] {
        let entities = try WorldEntity.read(.list(type: 10, nodes), dataVersion: dataVersion)
        guard entities.allSatisfy({ !["minecraft:player", "Player", "player"].contains($0.id) }) else {
            throw WorldError.invalid("Players cannot be included in an entity operation")
        }
        guard nodes.reduce(0, { $0 + $1.byteCount }) <= 16 << 20 else { throw WorldError.invalid("Entity data exceeds 16 MiB") }
        return entities
    }

    package static func read(_ list: NBT?, dataVersion: Int? = nil, containerColumn: ColumnAddress? = nil, vehicle: Vehicle? = nil) throws -> [Self] {
        guard let list else { return [] }
        var result: [Self] = []
        func append(_ node: NBT, depth: Int, container: ColumnAddress?, vehicle: Vehicle?) throws {
            guard depth < 32, let id = node["id"]?.text else {
                throw WorldError.invalid("Invalid entity data")
            }
            let coordinates = node["Pos"]?.items.compactMap(\.number) ?? []
            guard coordinates.count == 3, coordinates.allSatisfy({ $0.isFinite && abs($0) < WorldLimits.serializedMagnitudeExclusive }) else {
                throw WorldError.invalid("Invalid entity position")
            }
            let attachment = try EntityAttachment.read(node, dataVersion: dataVersion, identifier: id)
            let yaw = attachment?.angles.x ?? node["Rotation"]?.items.first?.number ?? 0
            guard yaw.isFinite else { throw WorldError.invalid("Invalid entity rotation") }
            let stored = SIMD3(coordinates[0], coordinates[1], coordinates[2])
            let position = attachment?.position(fallback: stored) ?? stored
            guard [position.x, position.y, position.z].allSatisfy({ $0.isFinite && abs($0) < WorldLimits.serializedMagnitudeExclusive }) else {
                throw WorldError.invalid("Invalid entity anchor")
            }
            let angle = Float(yaw.truncatingRemainder(dividingBy: 360))
            result.append(
                Self(
                    id: id, position: position, yaw: angle, data: node, containerColumn: container, vehicle: vehicle,
                    version: dataVersion.map(EntityVersion.known)))
            let owner = container ?? ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
            if let passengers = node["Passengers"] {
                for passenger in try passengers.compounds("Passengers") {
                    try append(passenger, depth: depth + 1, container: owner, vehicle: Vehicle(id: id, yaw: angle))
                }
            }
        }
        for node in try list.compounds("Entities") { try append(node, depth: 0, container: containerColumn, vehicle: vehicle) }
        return result
    }
    package init(
        id: String, position: SIMD3<Double>, yaw: Float, data: NBT, containerColumn: ColumnAddress? = nil, vehicle: Vehicle? = nil,
        version: EntityVersion? = nil
    ) {
        self.id = id
        self.position = position
        self.yaw = yaw
        self.data = data
        self.containerColumn = containerColumn
        self.vehicle = vehicle
        self.version = version
    }
}

package struct BlockPosition: Hashable, Codable, Sendable {
    package let x: Int
    package let y: Int
    package let z: Int

    package static let zero = Self(x: 0, y: 0, z: 0)

    package static func containing(_ point: SIMD3<Double>) throws -> Self {
        guard let position = containingIfValid(point) else {
            throw WorldError.invalid("Keep coordinates inside the supported world range")
        }
        return position
    }

    package static func containingIfValid(_ point: SIMD3<Double>) -> Self? {
        guard CoordinateLimits.contains(point) else { return nil }
        return Self(x: Int(floor(point.x)), y: Int(floor(point.y)), z: Int(floor(point.z)))
    }

    package subscript(axis: BlockAxis) -> Int {
        switch axis {
        case .x: return x
        case .y: return y
        case .z: return z
        }
    }

    package func replacing(_ axis: BlockAxis, with value: Int) -> Self {
        Self(x: axis == .x ? value : x, y: axis == .y ? value : y, z: axis == .z ? value : z)
    }

    package static func + (left: Self, right: Self) -> Self {
        Self(x: left.x + right.x, y: left.y + right.y, z: left.z + right.z)
    }

    package static func + (left: Self, right: SIMD3<Int>) -> Self {
        Self(x: left.x + right.x, y: left.y + right.y, z: left.z + right.z)
    }

    package static func - (left: Self, right: Self) -> Self {
        Self(x: left.x - right.x, y: left.y - right.y, z: left.z - right.z)
    }
    package init(x: Int, y: Int, z: Int) {
        self.x = x
        self.y = y
        self.z = z
    }
}

package struct BlockEntity: Codable, Equatable, Sendable {
    package let position: BlockPosition
    package let data: NBT

    package static func read(_ list: NBT?, address: ColumnAddress) throws -> [Self] {
        guard let list else { return [] }
        var positions = Set<BlockPosition>()
        return try list.compounds("block entities").map { node in
            guard let x = node["x"]?.number, let y = node["y"]?.number, let z = node["z"]?.number,
                CoordinateLimits.contains(SIMD3(x, y, z)), [x, y, z].allSatisfy({ $0.rounded() == $0 }),
                floorDiv(Int(x), 16) == address.x, floorDiv(Int(z), 16) == address.z
            else { throw WorldError.invalid("Invalid block entity position") }
            let position = BlockPosition(x: Int(x), y: Int(y), z: Int(z))
            guard positions.insert(position).inserted else { throw WorldError.invalid("Duplicate block entity position") }
            return Self(position: position, data: node)
        }
    }

    package static func classified(_ nodes: [NBT], address: ColumnAddress, check: () throws -> Void = {}) throws -> (
        values: [Int: Self], reasons: [Int: String]
    ) {
        var valid: [Int: Self] = [:]
        var reasons: [Int: String] = [:]
        var positions: [BlockPosition: Int] = [:]
        for (index, node) in nodes.enumerated() {
            try check()
            do {
                let entity = try read(.list(type: 10, [node]), address: address)[0]
                valid[index] = entity
                positions[entity.position, default: 0] += 1
            } catch { reasons[index] = error.localizedDescription }
        }
        for (index, entity) in valid where positions[entity.position] != 1 {
            valid[index] = nil
            reasons[index] = "Duplicate block entity position"
        }
        return (valid, reasons)
    }
    package init(position: BlockPosition, data: NBT) {
        self.position = position
        self.data = data
    }
}

extension BlockEntity {
    package func translated(by offset: BlockPosition, dataVersion: Int? = nil) throws -> Self {
        let data = try ObjectAnchors.map(data, dataVersion: dataVersion) { $0 + offset }
        return Self(position: position, data: data).moved(to: position + offset)
    }

    package func moved(to p: BlockPosition) -> Self {
        guard case .compound(var fields) = data else { return self }
        fields["x"] = .int(Int32(p.x))
        fields["y"] = .int(Int32(p.y))
        fields["z"] = .int(Int32(p.z))
        return Self(position: p, data: .compound(fields))
    }
}
