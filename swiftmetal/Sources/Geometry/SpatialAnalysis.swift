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
    static func report(_ value: BlockClipboard,colors: [String: SIMD3<Double>] = [:]) throws -> SpatialReport {
        try value.validate()
        let grid = VoxelGrid(value)
        var materials: [String: Int] = [:],occupied = 0,faces = 0
        for i in value.indices.indices where grid.known[i] {
            materials[value.palette[Int(value.indices[i])].identifier,default: 0] += 1
            if grid.solid[i] {
                occupied += 1
                for n in grid.neighbors(i) where n == nil || !grid.solid[n!] { faces += 1 }
            }
        }
        var seen = [Bool](repeating: false,count: value.indices.count),components = 0,largest = 0,rooms: [Int] = []
        for start in seen.indices where !seen[start] && grid.known[start] {
            let solid = grid.solid[start]
            var queue = [start],cursor = 0,open = false
            seen[start] = true
            while cursor < queue.count {
                let i = queue[cursor]; cursor += 1
                for candidate in grid.neighbors(i) {
                    guard let n = candidate,grid.known[n] else { open = true; continue }
                    if !seen[n] && grid.solid[n] == solid { seen[n] = true; queue.append(n) }
                }
            }
            if solid { components += 1; largest = max(largest,queue.count) }
            else if !open { rooms.append(queue.count) }
        }
        return SpatialReport(size: [value.size.x,value.size.y,value.size.z],knownCells: grid.known.filter { $0 }.count,
            omittedCells: grid.known.filter { !$0 }.count,occupiedCells: occupied,exposedFaces: faces,
            connectedComponents: components,largestComponent: largest,enclosedAirVolumes: rooms.sorted(by: >),materials: materials,
            entityRoots: value.entities?.count ?? 0,blockEntities: value.objects.count,
            connectivity: "Six face neighbors; non-air occupied; omitted cells open the boundary",placement: try PlacementAnalysis.report(value),aesthetics: try AestheticAnalysis.report(value,colors: colors))
    }

    static func morphology(_ value: BlockClipboard,radius: Int,dilate: Bool,material: BlockState) throws -> BlockClipboard {
        try value.validate()
        guard (1...32).contains(radius),!material.isAir,!material.isOmitted else { throw WorldError.invalid("Morphology requires a solid material and radius 1…32") }
        let grid = VoxelGrid(value)
        var distance = [Int16](repeating: .max,count: value.indices.count),queue: [Int] = [],cursor = 0
        for i in distance.indices {
            if grid.solid[i] == dilate && grid.known[i] { distance[i] = 0; queue.append(i) }
            else if !dilate && grid.neighbors(i).contains(where: { $0 == nil || !grid.known[$0!] }) { distance[i] = 1; queue.append(i) }
        }
        while cursor < queue.count {
            let i = queue[cursor]; cursor += 1
            guard distance[i] < radius else { continue }
            for n in grid.neighbors(i).compactMap({ $0 }) where grid.known[n] && distance[n] > distance[i]+1 {
                distance[n] = distance[i]+1; queue.append(n)
            }
        }
        var palette = value.palette,indices = value.indices
        let replacement = dilate ? material : BlockFill.air
        if !palette.contains(replacement) { palette.append(replacement) }
        let id = UInt32(palette.firstIndex(of: replacement)!)
        for i in indices.indices where grid.known[i] && grid.solid[i] != dilate && distance[i] <= radius { indices[i] = id }
        let objects = value.objects.filter { object in
            let p = object.position,i = p.x+p.z*value.size.x+p.y*value.size.x*value.size.z
            return indices[i] == value.indices[i]
        }
        let result = BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: palette,indices: indices,objects: objects,entities: value.entities)
        try result.validate(); return result
    }

    static func signedDistance(_ value: BlockClipboard) throws -> [Int32] {
        try value.validate()
        let grid = VoxelGrid(value)
        var distance = [Int32](repeating: .max,count: value.indices.count),queue: [Int] = [],cursor = 0
        for i in distance.indices where grid.known[i] {
            if grid.neighbors(i).contains(where: { n in n == nil || !grid.known[n!] || grid.solid[n!] != grid.solid[i] }) {
                distance[i] = 1; queue.append(i)
            }
        }
        while cursor < queue.count {
            let i = queue[cursor]; cursor += 1
            for n in grid.neighbors(i).compactMap({ $0 }) where grid.known[n] && distance[n] > distance[i]+1 {
                distance[n] = distance[i]+1; queue.append(n)
            }
        }
        return distance.indices.map { !grid.known[$0] ? 0 : grid.solid[$0] ? -distance[$0] : distance[$0] }
    }
}

struct VoxelGrid {
    let size: SIMD3<Int>
    let known: [Bool]
    let solid: [Bool]
    init(_ value: BlockClipboard) {
        size = value.size
        known = value.indices.map { $0 != BlockClipboard.omitted }
        solid = value.indices.map { $0 != BlockClipboard.omitted && !value.palette[Int($0)].isAir }
    }
    func neighbors(_ i: Int) -> [Int?] {
        let x = i%size.x,z = i/size.x%size.z,y = i/(size.x*size.z),plane = size.x*size.z
        return [x > 0 ? i-1 : nil,x+1 < size.x ? i+1 : nil,z > 0 ? i-size.x : nil,z+1 < size.z ? i+size.x : nil,
            y > 0 ? i-plane : nil,y+1 < size.y ? i+plane : nil]
    }
}
