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
    static let cellLimit = 1 << 26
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
    var withoutEntities: Self {
        var copy = self; copy.entities = nil; return copy
    }
    func state(_ p: BlockPosition) -> BlockState? {
        let index = indices[p.x+p.z*size.x+p.y*size.x*size.z]
        return index == Self.omitted ? nil : palette[Int(index)]
    }

    func validate() throws {
        try EntityTree.validate(entities ?? [])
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

    static func capture(_ selection: BlockSelection,columns: [ColumnAddress: ChunkColumn]) throws -> Self {
        let versions = Set(columns.values.map(\.dataVersion))
        guard versions.count == 1,let version = versions.first,version > 0,version <= Int32.max else {
            throw WorldError.invalid("Copied columns must have one known DataVersion; version conversion is not supported")
        }
        let size = selection.dimensions
        var palette: [BlockState] = [], lookup: [BlockState: UInt32] = [:], indices: [UInt32] = [], objects: [BlockEntity] = []
        indices.reserveCapacity(selection.volume)
        for y in selection.lower.y...selection.upper.y { for z in selection.lower.z...selection.upper.z { for x in selection.lower.x...selection.upper.x {
            let p = BlockPosition(x: x,y: y,z: z)
            guard let column = columns[p.column] else { throw WorldError.invalid("The copied region is not fully available") }
            let state = column.sections[p.section]?.state(x & 15,y & 15,z & 15) ?? BlockFill.air
            if state.isOmitted { indices.append(Self.omitted); continue }
            if lookup[state] == nil { lookup[state] = UInt32(palette.count); palette.append(state) }
            indices.append(lookup[state]!)
        } } }
        for column in columns.values { for object in column.blockEntities where selection.contains(object.position) {
            let p = object.position
            objects.append(object.moved(to: BlockPosition(x: p.x-selection.lower.x,y: p.y-selection.lower.y,z: p.z-selection.lower.z)))
        } }
        let entities = try columns.keys.sorted().flatMap { try EntityTree.roots(columns[$0]!.entities) }.filter { try selection.contains(EntityTree.block($0)) }
        let local = try EntityTree.translated(entities,by: -selection.lower.vector)
        return Self(dataVersion: version,size: size,palette: palette.isEmpty ? [BlockFill.air] : palette,indices: indices,objects: objects,entities: local.isEmpty ? nil : local)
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
    case box = "Box", hollow = "Hollow", shell = "Shell", walls = "Walls", interior = "Interior", frame = "Frame", ellipsoid = "Ellipsoid", cylinder = "Cylinder", floor = "Floor", ceiling = "Ceiling"
    var usesThickness: Bool { [.hollow,.shell,.walls,.interior,.floor,.ceiling].contains(self) }

    static func depth(_ p: BlockPosition,in selection: BlockSelection,horizontal: Bool = false) -> Int {
        let sides = [p.x-selection.lower.x,selection.upper.x-p.x,p.z-selection.lower.z,selection.upper.z-p.z]
        return horizontal ? sides.min()! : min(sides.min()!,p.y-selection.lower.y,selection.upper.y-p.y)
    }

    func contains(_ p: BlockPosition,in selection: BlockSelection,thickness: Int = 1) -> Bool {
        guard selection.contains(p) else { return false }
        let layers = max(1,thickness)
        switch self {
        case .box,.hollow: return true
        case .shell: return Self.depth(p,in: selection) < layers
        case .walls: return Self.depth(p,in: selection,horizontal: true) < layers
        case .interior: return Self.depth(p,in: selection) >= layers
        case .floor: return p.y-selection.lower.y < layers
        case .ceiling: return selection.upper.y-p.y < layers
        case .frame:
            return [p.x == selection.lower.x || p.x == selection.upper.x,p.y == selection.lower.y || p.y == selection.upper.y,p.z == selection.lower.z || p.z == selection.upper.z].filter { $0 }.count >= 2
        case .cylinder:
            let size = selection.dimensions
            let x = Double(2*(p.x-selection.lower.x)+1-size.x)/Double(size.x)
            let z = Double(2*(p.z-selection.lower.z)+1-size.z)/Double(size.z)
            return x*x+z*z <= 1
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
    var predicate: BlockPredicate = .any
    var pattern: BlockPattern? = nil
    var includeAir = true
    var cells: Set<BlockPosition>? = nil
    var removeEntities = false
    var preserveEntityIDs = false
    var changesBlocks = true
    var thickness = 1
    var recoveryExpected: BlockClipboard? = nil
    var entityPatch: EntityPatch? = nil
}
