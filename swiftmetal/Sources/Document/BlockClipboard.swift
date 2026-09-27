import Foundation

struct BlockClipboard: Codable, Sendable {
    static let omitted = UInt32.max
    let size: SIMD3<Int>
    let palette: [BlockState]
    let indices: [UInt32]
    let objects: [BlockEntity]

    func selection(at p: BlockPosition) -> BlockSelection {
        BlockSelection(p,BlockPosition(x: p.x+size.x-1,y: p.y+size.y-1,z: p.z+size.z-1))
    }
    func state(_ p: BlockPosition) -> BlockState? {
        let index = indices[p.x+p.z*size.x+p.y*size.x*size.z]
        return index == Self.omitted ? nil : palette[Int(index)]
    }

    func validate() throws {
        guard size.x > 0,size.y > 0,size.z > 0,size.x <= 4_194_304,size.y <= 384,size.z <= 4_194_304,
              size.x <= 4_194_304/size.z/size.y,indices.count == size.x*size.y*size.z,
              !palette.isEmpty,palette.count <= 65536,Set(palette).count == palette.count,
              indices.allSatisfy({ $0 == Self.omitted || Int($0) < palette.count }),
              Set(objects.map(\.position)).count == objects.count,objects.count <= 16384,objects.allSatisfy({ o in
                  let p = o.position
                  guard case .compound = o.data, let id = o.data["id"]?.text,!id.isEmpty else { return false }
                  return p.x >= 0 && p.x < size.x && p.y >= 0 && p.y < size.y && p.z >= 0 && p.z < size.z
              }) else { throw WorldError.invalid("Invalid or oversized block clipboard") }
    }

    static func capture(_ selection: BlockSelection,columns: [ColumnAddress: ChunkColumn]) throws -> Self {
        let size = selection.dimensions
        var palette: [BlockState] = [], lookup: [BlockState: UInt32] = [:], indices: [UInt32] = [], objects: [BlockEntity] = []
        indices.reserveCapacity(selection.volume)
        for y in selection.lower.y...selection.upper.y { for z in selection.lower.z...selection.upper.z { for x in selection.lower.x...selection.upper.x {
            let p = BlockPosition(x: x,y: y,z: z)
            guard let column = columns[p.column] else { throw WorldError.invalid("The copied region is not fully available") }
            let state = column.sections[p.section]?.state(x & 15,y & 15,z & 15) ?? BlockFill.air
            if lookup[state] == nil { lookup[state] = UInt32(palette.count); palette.append(state) }
            indices.append(lookup[state]!)
        } } }
        for column in columns.values { for object in column.blockEntities where selection.contains(object.position) {
            let p = object.position
            objects.append(object.moved(to: BlockPosition(x: p.x-selection.lower.x,y: p.y-selection.lower.y,z: p.z-selection.lower.z)))
        } }
        return Self(size: size,palette: palette,indices: indices,objects: objects)
    }
}

extension BlockEntity {
    func moved(to p: BlockPosition) -> Self {
        guard case .compound(var fields) = data else { return self }
        fields["x"] = .int(Int32(p.x)); fields["y"] = .int(Int32(p.y)); fields["z"] = .int(Int32(p.z))
        return Self(position: p,data: .compound(fields))
    }
}

enum SelectionShape: String, CaseIterable, Sendable {
    case box = "Box", shell = "Shell", ellipsoid = "Ellipsoid"
    func contains(_ p: BlockPosition,in selection: BlockSelection) -> Bool {
        guard selection.contains(p) else { return false }
        switch self {
        case .box: return true
        case .shell: return p.x == selection.lower.x || p.x == selection.upper.x || p.y == selection.lower.y || p.y == selection.upper.y || p.z == selection.lower.z || p.z == selection.upper.z
        case .ellipsoid:
            let size = selection.dimensions
            let x = Double(2*(p.x-selection.lower.x)+1-size.x)/Double(size.x)
            let y = Double(2*(p.y-selection.lower.y)+1-size.y)/Double(size.y)
            let z = Double(2*(p.z-selection.lower.z)+1-size.z)/Double(size.z)
            return x*x+y*y+z*z <= 1
        }
    }
}

struct RegionEdit: Sendable {
    let selection: BlockSelection
    let state: BlockState
    var matching: BlockState? = nil
    var shape: SelectionShape = .box
    var clipboard: BlockClipboard? = nil
}
