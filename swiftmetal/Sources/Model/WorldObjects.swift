import Foundation

struct WorldEntity: Codable, Equatable, Sendable {
    let id: String
    let position: SIMD3<Double>
    let yaw: Float
    let data: NBT

    var referenceIdentifier: String {
        guard id == "minecraft:item" else { return id }
        return (data["Item"] ?? data["item"])?["id"]?.text ?? id
    }

    static func validateRoots(_ nodes: [NBT]) throws {
        let entities = try WorldEntity.read(.list(type: 10,nodes))
        guard entities.allSatisfy({ !["minecraft:player","Player","player"].contains($0.id) }) else { throw WorldError.invalid("Players cannot be included in an entity operation") }
        guard nodes.reduce(0,{ $0+$1.byteCount }) <= 16 << 20 else { throw WorldError.invalid("Entity data exceeds 16 MiB") }
    }

    static func read(_ list: NBT?) throws -> [Self] {
        guard let list else { return [] }
        var result: [Self] = []
        func append(_ node: NBT, depth: Int) throws {
            guard depth < 32, result.count < 16384, let id = node["id"]?.text else {
                throw WorldError.invalid("Invalid entity data")
            }
            let coordinates = node["Pos"]?.items.compactMap(\.number) ?? []
            guard coordinates.count == 3, coordinates.allSatisfy({ $0.isFinite && abs($0) < 30_000_001 }) else {
                throw WorldError.invalid("Invalid entity position")
            }
            let yaw = node["Rotation"]?.items.first?.number ?? 0
            guard yaw.isFinite else { throw WorldError.invalid("Invalid entity rotation") }
            result.append(Self(id: id,position: SIMD3(coordinates[0],coordinates[1],coordinates[2]),yaw: Float(yaw.truncatingRemainder(dividingBy: 360)),data: node))
            if let passengers = node["Passengers"] {
                for passenger in try passengers.compounds("Passengers") { try append(passenger,depth: depth+1) }
            }
        }
        for node in try list.compounds("Entities") { try append(node,depth: 0) }
        return result
    }
}

struct BlockPosition: Hashable, Codable, Sendable {
    let x: Int
    let y: Int
    let z: Int

    static let zero = Self(x: 0,y: 0,z: 0)

    static func containing(_ point: SIMD3<Double>) throws -> Self {
        guard [point.x,point.y,point.z].allSatisfy({ $0.isFinite && abs($0) < 30_000_001 }) else {
            throw WorldError.invalid("Keep coordinates inside the supported world range")
        }
        let position = Self(x: Int(floor(point.x)),y: Int(floor(point.y)),z: Int(floor(point.z)))
        try BlockSelection(position,position).validateRange()
        return position
    }

    subscript(axis: BlockAxis) -> Int {
        switch axis {
        case .x: return x
        case .y: return y
        case .z: return z
        }
    }

    func replacing(_ axis: BlockAxis,with value: Int) -> Self {
        Self(x: axis == .x ? value : x,y: axis == .y ? value : y,z: axis == .z ? value : z)
    }

    static func + (left: Self,right: Self) -> Self {
        Self(x: left.x+right.x,y: left.y+right.y,z: left.z+right.z)
    }

    static func + (left: Self,right: SIMD3<Int>) -> Self {
        Self(x: left.x+right.x,y: left.y+right.y,z: left.z+right.z)
    }

    static func - (left: Self,right: Self) -> Self {
        Self(x: left.x-right.x,y: left.y-right.y,z: left.z-right.z)
    }
}

struct BlockEntity: Codable, Equatable, Sendable {
    let position: BlockPosition
    let data: NBT

    static func read(_ list: NBT?, address: ColumnAddress) throws -> [Self] {
        guard let list else { return [] }
        var positions = Set<BlockPosition>()
        return try list.compounds("block entities").map { node in
            guard let x = node["x"]?.number, let y = node["y"]?.number, let z = node["z"]?.number,
                  [x,y,z].allSatisfy({ $0.isFinite && $0.rounded() == $0 && abs($0) < 30_000_001 }),
                  floorDiv(Int(x),16) == address.x, floorDiv(Int(z),16) == address.z,
                  y >= -2048, y < 2048 else { throw WorldError.invalid("Invalid block entity position") }
            let position = BlockPosition(x: Int(x),y: Int(y),z: Int(z))
            guard positions.insert(position).inserted else { throw WorldError.invalid("Duplicate block entity position") }
            return Self(position: position,data: node)
        }
    }
}

extension BlockEntity {
    func moved(to p: BlockPosition) -> Self {
        guard case .compound(var fields) = data else { return self }
        fields["x"] = .int(Int32(p.x)); fields["y"] = .int(Int32(p.y)); fields["z"] = .int(Int32(p.z))
        return Self(position: p,data: .compound(fields))
    }
}
