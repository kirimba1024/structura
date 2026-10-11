import Foundation

struct BlockClipboard: Codable, Sendable {
    func compactingPalette() throws -> Self {
        guard palette.count <= 65536 else { throw WorldError.invalid("Structure palette is oversized") }
        var unique: [BlockState] = [],lookup: [BlockState: UInt32] = [:],remap: [UInt32] = []
        for state in palette {
            if lookup[state] == nil { lookup[state] = UInt32(unique.count); unique.append(state) }
            remap.append(lookup[state]!)
        }
        let mapped = try indices.map { index -> UInt32 in
            if index == Self.omitted { return index }
            guard remap.indices.contains(Int(index)) else { throw WorldError.invalid("Invalid palette reference") }
            return remap[Int(index)]
        }
        let result = Self(dataVersion: dataVersion,size: size,palette: unique,indices: mapped,objects: objects,entities: entities)
        try result.validate(); return result
    }
    static let omitted = UInt32.max
    static let cellLimit = DocumentLimits.cells
    static let objectLimit = 1 << 18
    let dataVersion: Int
    let size: SIMD3<Int>
    let palette: [BlockState]
    let indices: [UInt32]
    let objects: [BlockEntity]
    var entities: [NBT]? = nil

    func selection(at p: BlockPosition) -> BlockSelection {
        BlockSelection(p,BlockPosition(x: p.x+size.x-1,y: p.y+size.y-1,z: p.z+size.z-1))
    }
    var isEntityOnly: Bool { !(entities ?? []).isEmpty && indices.allSatisfy { $0 == Self.omitted } }
    var withoutEntities: Self {
        var copy = self; copy.entities = nil; return copy
    }
    func state(_ p: BlockPosition) -> BlockState? {
        let index = indices[p.x+p.z*size.x+p.y*size.x*size.z]
        return index == Self.omitted ? nil : palette[Int(index)]
    }

    func validate() throws {
        try WorldEntity.validateRoots(entities ?? [])
        guard dataVersion > 0,dataVersion <= Int32.max,size.x > 0,size.y > 0,size.z > 0,size.x <= 4_194_304,size.y <= 4096,size.z <= 4_194_304,
              size.x <= Self.cellLimit/size.z/size.y,indices.count == size.x*size.y*size.z,
              !palette.isEmpty,!palette.contains(.omitted),palette.count <= 65536,Set(palette).count == palette.count,
              indices.allSatisfy({ $0 == Self.omitted || Int($0) < palette.count }),
              Set(objects.map(\.position)).count == objects.count,objects.count <= Self.objectLimit,objects.allSatisfy({ o in
                  let p = o.position
                  guard case .compound = o.data, let id = o.data["id"]?.text,!id.isEmpty else { return false }
                  return p.x >= 0 && p.x < size.x && p.y >= 0 && p.y < size.y && p.z >= 0 && p.z < size.z
              }) else { throw WorldError.invalid("Invalid or oversized block clipboard") }
    }
}
