import Foundation

struct LightPage: Codable,Sendable {
    let sky: Data?
    let block: Data?
    init(_ section: NBT) throws {
        func bytes(_ name: String) throws -> Data? {
            guard let node = section[name] else { return nil }
            if case .bytes(let data) = node,data.isEmpty { return nil }
            guard case .bytes(let data) = node,data.count == 2048 else { throw WorldError.invalid("Invalid \(name) nibble array") }
            return data
        }
        sky = try bytes("SkyLight"); block = try bytes("BlockLight")
    }
    func sample(_ x: Int,_ y: Int,_ z: Int) -> UInt8 {
        let index = (x & 15)+(z & 15)*16+(y & 15)*256,shift = (index & 1)*4
        return ((sky?[index/2] ?? 0) >> shift & 15) << 4 | ((block?[index/2] ?? 0) >> shift & 15)
    }
}

enum VoxelLighting {
    static func sample(_ point: BlockPosition,column: ChunkColumn,neighbors: [ColumnAddress: ChunkColumn]) -> UInt8 {
        let source = point.column == column.address ? column : neighbors[point.column]
        return source?.lights?[point.section]?.sample(point.x,point.y,point.z) ?? 255
    }
    static func factor(_ packed: UInt8) -> Float {
        let level = Float(max(packed & 15,packed >> 4))/15
        return 0.03+0.97*level/(4-3*level)
    }
}
