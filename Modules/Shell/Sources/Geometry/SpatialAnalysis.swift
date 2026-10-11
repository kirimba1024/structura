import WorldModel
import Foundation

struct SpatialReport: Codable, Sendable {
    let size: [Int]
    let knownCells: Int
    let omittedCells: Int
    let occupiedCells: Int
    let exposedFaces: Int
    let connectedComponents: Int
    let largestComponent: Int
    let enclosedAirVolumes: [Int]
    let materials: [String: Int]
    let entityRoots: Int
    let blockEntities: Int
    let connectivity: String
    let placement: PlacementReport
    let aesthetics: AestheticReport
}

enum SpatialAnalysis {
    static func report(_ value: BlockClipboard,colors: [String: SIMD3<Double>] = [:],guide: ResourceGuide? = nil,check: @Sendable () throws -> Void = {}) throws -> SpatialReport {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value,check: check)
        let components = try VoxelComponents.label(grid.solid,size: value.size,connectivity: 6,check: check).sizes
        let air = try grid.air(check: check)
        let rooms = try VoxelComponents.label(air,size: value.size,connectivity: 6,known: grid.known,check: check).enclosedSizes
        let traits = value.palette.map { BlockTraits($0,guide: guide) }
        return try report(value,grid: grid,components: components,rooms: rooms,traits: traits,colors: colors,guide: guide,check: check)
    }

    static func report(_ value: BlockClipboard,grid: VoxelGrid,components: [Int],rooms: [Int],traits: [BlockTraits],colors: [String: SIMD3<Double>],guide: ResourceGuide?,check: @Sendable () throws -> Void) throws -> SpatialReport {
        var materials: [String: Int] = [:],occupied = 0,faces = 0
        for i in value.indices.indices {
            if i & 4095 == 0 { try check() }
            guard grid.known[i] else { continue }
            materials[value.palette[Int(value.indices[i])].identifier,default: 0] += 1
            if grid.solid[i] {
                occupied += 1
                for n in grid.neighbors(i) where n == nil || !grid.solid[n!] { faces += 1 }
            }
        }
        return SpatialReport(size: [value.size.x,value.size.y,value.size.z],knownCells: grid.known.filter { $0 }.count,
            omittedCells: grid.known.filter { !$0 }.count,occupiedCells: occupied,exposedFaces: faces,
            connectedComponents: components.count,largestComponent: components.max() ?? 0,enclosedAirVolumes: rooms.sorted(by: >),materials: materials,
            entityRoots: value.entities?.count ?? 0,blockEntities: value.objects.count,
            connectivity: "Six face neighbors; non-air occupied; omitted cells open the boundary",placement: try PlacementAnalysis.report(value,grid: grid,check: check),aesthetics: try AestheticAnalysis.report(value,grid: grid,components: components,traits: traits,colors: colors,check: check))
    }

    static func morphology(_ value: BlockClipboard,radius: Int,dilate: Bool,material: BlockState,check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        try check()
        try value.validate()
        guard (1...32).contains(radius),!material.isAir,!material.isOmitted else { throw WorldError.invalid("Morphology requires a solid material and radius 1…32") }
        let grid = try VoxelGrid(value,check: check)
        var distance = [Int16](repeating: .max,count: value.indices.count),queue: [Int] = [],cursor = 0
        for i in distance.indices {
            if i & 4095 == 0 { try check() }
            if grid.solid[i] == dilate && grid.known[i] { distance[i] = 0; queue.append(i) }
            else if !dilate && grid.neighbors(i).contains(where: { $0 == nil || !grid.known[$0!] }) { distance[i] = 1; queue.append(i) }
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]; cursor += 1
            guard distance[i] < radius else { continue }
            for n in grid.neighbors(i).compactMap({ $0 }) where grid.known[n] && distance[n] > distance[i]+1 {
                distance[n] = distance[i]+1; queue.append(n)
            }
        }
        var palette = value.palette,indices = value.indices
        let replacement = dilate ? material : BlockState.air
        if !palette.contains(replacement) { palette.append(replacement) }
        let id = UInt32(palette.firstIndex(of: replacement)!)
        for i in indices.indices {
            if i & 4095 == 0 { try check() }
            if grid.known[i] && grid.solid[i] != dilate && distance[i] <= radius { indices[i] = id }
        }
        let objects = value.objects.filter { object in
            let p = object.position,i = p.x+p.z*value.size.x+p.y*value.size.x*value.size.z
            return indices[i] == value.indices[i]
        }
        let result = BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: palette,indices: indices,objects: objects,entities: value.entities)
        try result.validate(); return result
    }

    static func signedDistance(_ value: BlockClipboard,check: @Sendable () throws -> Void = {}) throws -> [Int32] {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value,check: check)
        var distance = [Int32](repeating: .max,count: value.indices.count),queue: [Int] = [],cursor = 0
        for i in distance.indices {
            if i & 4095 == 0 { try check() }
            guard grid.known[i] else { continue }
            if grid.neighbors(i).contains(where: { n in n == nil || !grid.known[n!] || grid.solid[n!] != grid.solid[i] }) {
                distance[i] = 1; queue.append(i)
            }
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]; cursor += 1
            for n in grid.neighbors(i).compactMap({ $0 }) where grid.known[n] && distance[n] > distance[i]+1 {
                distance[n] = distance[i]+1; queue.append(n)
            }
        }
        return try distance.indices.map { i in
            if i & 4095 == 0 { try check() }
            return !grid.known[i] ? 0 : grid.solid[i] ? -distance[i] : distance[i]
        }
    }
}

struct VoxelGrid {
    let size: SIMD3<Int>
    let known: [Bool]
    let solid: [Bool]
    init(_ value: BlockClipboard,check: @Sendable () throws -> Void = {}) rethrows {
        try check()
        size = value.size
        var known = [Bool](repeating: false,count: value.indices.count),solid = known
        for i in value.indices.indices {
            if i & 4095 == 0 { try check() }
            known[i] = value.indices[i] != BlockClipboard.omitted
            solid[i] = known[i] && !value.palette[Int(value.indices[i])].isAir
        }
        self.known = known; self.solid = solid
    }
    func air(check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        try known.indices.map { i in
            if i & 4095 == 0 { try check() }
            return known[i] && !solid[i]
        }
    }
    func neighbors(_ i: Int) -> [Int?] {
        let x = i%size.x,z = i/size.x%size.z,y = i/(size.x*size.z),plane = size.x*size.z
        return [x > 0 ? i-1 : nil,x+1 < size.x ? i+1 : nil,z > 0 ? i-size.x : nil,z+1 < size.z ? i+size.x : nil,
            y > 0 ? i-plane : nil,y+1 < size.y ? i+plane : nil]
    }
}
