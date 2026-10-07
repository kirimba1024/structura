import Foundation

struct ColumnAddress: Hashable, Codable, Sendable, Comparable {
    let x: Int
    let z: Int

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.x == rhs.x ? lhs.z < rhs.z : lhs.x < rhs.x
    }

    func offset(_ x: Int, _ z: Int) -> Self { Self(x: self.x + x, z: self.z + z) }
    var neighbors: [Self] { [offset(-1,0),offset(1,0),offset(0,-1),offset(0,1),offset(-1,-1),offset(-1,1),offset(1,-1),offset(1,1)] }
}

func floorDiv(_ value: Int, _ divisor: Int) -> Int {
    let quotient = value / divisor
    return value % divisor < 0 ? quotient - 1 : quotient
}

struct BlockState: Hashable, Codable, Sendable {
    let name: String
    let properties: [String: String]
    static let air = BlockState(name: "minecraft:air",properties: [:])
    static let omitted = BlockState(name: "structura:omitted",properties: [:])
    var isOmitted: Bool { self == Self.omitted }
    var isAir: Bool { ["minecraft:air", "minecraft:cave_air", "minecraft:void_air"].contains(name) }
}

struct SectionPage: Equatable, Codable, Sendable {
    let y: Int
    let palette: [BlockState]
    let indices: SectionIndices

    init(y: Int,palette: [BlockState],indices: [UInt16]) {
        self.y = y; self.palette = palette; self.indices = SectionIndices(indices)
    }

    var byteCount: Int { indices.byteCount+palette.count*128+64 }

    func state(_ x: Int, _ y: Int, _ z: Int) -> BlockState {
        palette[Int(indices[x + z * 16 + y * 256])]
    }
}

extension ChunkColumn {
    func surface(x: Int,z: Int) -> Int? {
        for sy in sections.keys.sorted(by: >) {
            let page = sections[sy]!
            for y in stride(from: 15,through: 0,by: -1) {
                let state = page.state(x & 15,y,z & 15)
                if !state.isAir && !state.isOmitted { return sy*16+y }
            }
        }
        return nil
    }
}

struct ChunkColumn: Codable, Equatable, Sendable {
    let address: ColumnAddress
    let dataVersion: Int
    let sections: [Int: SectionPage]
    let sourceBytes: Int
    let fingerprint: UInt32
    var entities: [WorldEntity] = []
    var blockEntities: [BlockEntity] = []
    var biomes: [Int: BiomePage]? = nil
    var generationStatus: String? = nil
    var isFullyGenerated: Bool { generationStatus == nil || generationStatus == "full" || generationStatus == "minecraft:full" }
    var byteCount: Int {
        sections.values.reduce(sourceBytes) { $0 + $1.byteCount } +
        entities.reduce(0) { $0+$1.data.byteCount } + blockEntities.reduce(0) { $0+$1.data.byteCount } + (biomes?.count ?? 0)*256
    }
}

struct WorldLocation: Sendable {
    let position: SIMD3<Double>
    let yaw: Double
    let pitch: Double
    let name: String
}

enum WorldError: Error, LocalizedError, Sendable {
    case invalid(String)
    case notGenerated
    var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        case .notGenerated: "Chunk is not fully generated"
        }
    }
}
