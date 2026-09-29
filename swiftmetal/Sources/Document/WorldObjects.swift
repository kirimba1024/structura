import Foundation

struct WorldEntity: Codable, Equatable, Sendable {
    let id: String
    let position: SIMD3<Double>
    let yaw: Float
    let data: NBT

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

extension NBT {
    var integer: Int? { number.flatMap { Int(exactly: $0) } }
    var byteCount: Int {
        switch self {
        case .compound(let fields): fields.reduce(64) { $0+$1.key.utf8.count+64+$1.value.byteCount }
        case .list(_,let values): values.reduce(32) { $0+32+$1.byteCount }
        case .string(let value): value.utf8.count+32
        case .bytes(let data): data.count+32
        case .ints(let values): values.count*4+32
        case .longs(let values): values.count*8+32
        default: 16
        }
    }
}
