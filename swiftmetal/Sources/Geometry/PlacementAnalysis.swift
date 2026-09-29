import Foundation

struct PlacementReport: Codable, Sendable {
    let doors: Int
    let omittedDoorApproaches: [[Int]]
    let blockedDoorApproaches: [[Int]]
    let enclosedOmittedVolumes: [Int]
}

enum PlacementAnalysis {
    static func report(_ value: BlockClipboard) throws -> PlacementReport {
        try value.validate()
        let grid = VoxelGrid(value),pockets = enclosedOmitted(value)
        var doors = 0,missing: Set<BlockPosition> = [],blocked: Set<BlockPosition> = []
        for i in value.indices.indices where grid.known[i] {
            let state = value.palette[Int(value.indices[i])]
            guard state.name.hasSuffix("_door"),state.properties["half"] == "lower",let step = facing[state.properties["facing"] ?? ""] else { continue }
            doors += 1
            let p = position(i,size: value.size)
            for sign in [-1,1] { for distance in 1...2 { for y in 0...1 {
                let target = BlockPosition(x: p.x+step.x*sign*distance,y: p.y+y,z: p.z+step.z*sign*distance)
                guard let index = index(target,size: value.size),grid.known[index] else { missing.insert(target); continue }
                if grid.solid[index] { blocked.insert(target) }
            } } }
        }
        func points(_ values: Set<BlockPosition>) -> [[Int]] { values.map { [$0.x,$0.y,$0.z] }.sorted { $0.lexicographicallyPrecedes($1) } }
        return PlacementReport(doors: doors,omittedDoorApproaches: points(missing),blockedDoorApproaches: points(blocked),enclosedOmittedVolumes: pockets.map(\.count).sorted(by: >))
    }

    static func enclosedOmitted(_ value: BlockClipboard) -> [[Int]] {
        let grid = VoxelGrid(value)
        var seen = [Bool](repeating: false,count: value.indices.count),result: [[Int]] = []
        for start in seen.indices where !seen[start] && !grid.known[start] {
            var queue = [start],cursor = 0,open = false; seen[start] = true
            while cursor < queue.count {
                let current = queue[cursor]; cursor += 1
                for candidate in grid.neighbors(current) {
                    guard let n = candidate else { open = true; continue }
                    if !seen[n] && !grid.known[n] { seen[n] = true; queue.append(n) }
                }
            }
            if !open { result.append(queue) }
        }
        return result
    }

    static func largestComponent(_ value: BlockClipboard,connectivity: Int = 26) throws -> BlockClipboard {
        try ComponentFilter.keeping(value,maximumParts: 1,connectivity: connectivity)
    }

    static func prepare(_ value: BlockClipboard) throws -> BlockClipboard {
        try value.validate()
        let grid = VoxelGrid(value)
        var replacement = [BlockState?](repeating: nil,count: value.indices.count)
        for pocket in enclosedOmitted(value) { for index in pocket { replacement[index] = BlockFill.air } }
        let nonconnecting = ["sign","torch","banner","ladder","lever","button","pressure_plate","carpet","rail","tripwire","trapdoor","door","slab","stairs","bed","flower_pot","campfire","lantern","skull","head"]
        for i in value.indices.indices where grid.known[i] {
            let state = value.palette[Int(value.indices[i])],p = position(i,size: value.size)
            if state.name == "minecraft:bedrock" { replacement[i] = BlockState(name: "minecraft:cobblestone",properties: [:]) }
            if state.name.hasSuffix("_pane") || state.name == "minecraft:iron_bars" {
                var properties = state.properties
                for (name,step) in facing where properties[name] != nil {
                    let neighbor = index(BlockPosition(x: p.x+step.x,y: p.y,z: p.z+step.z),size: value.size)
                    let other = neighbor.flatMap { grid.known[$0] ? value.palette[Int(value.indices[$0])] : nil }
                    let connects = other.map { block in !block.isAir && !nonconnecting.contains { block.name.hasSuffix("_"+$0) || block.name == "minecraft:"+$0 } } ?? false
                    properties[name] = connects ? "true" : "false"
                }
                replacement[i] = BlockState(name: state.name,properties: properties)
            }
        }
        for point in try report(value).omittedDoorApproaches {
            if let i = index(BlockPosition(x: point[0],y: point[1],z: point[2]),size: value.size) { replacement[i] = BlockFill.air }
        }
        return try replacing(value,states: replacement)
    }

    static func replacing(_ value: BlockClipboard,states: [BlockState?]) throws -> BlockClipboard {
        var palette = value.palette,indices = value.indices,lookup = Dictionary(uniqueKeysWithValues: value.palette.enumerated().map { ($0.element,UInt32($0.offset)) })
        for (i,state) in states.enumerated() {
            guard let state else { continue }
            if lookup[state] == nil { lookup[state] = UInt32(palette.count); palette.append(state) }
            indices[i] = lookup[state]!
        }
        let result = BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: palette,indices: indices,
            objects: value.objects.filter { object in index(object.position,size: value.size).map { indices[$0] == value.indices[$0] } ?? false },entities: value.entities)
        try result.validate(); return result
    }
    static let facing = ["north":SIMD3(0,0,-1),"south":SIMD3(0,0,1),"east":SIMD3(1,0,0),"west":SIMD3(-1,0,0)]
    static func position(_ i: Int,size: SIMD3<Int>) -> BlockPosition { BlockPosition(x: i%size.x,y: i/(size.x*size.z),z: i/size.x%size.z) }
    static func index(_ p: BlockPosition,size: SIMD3<Int>) -> Int? {
        guard p.x >= 0,p.y >= 0,p.z >= 0,p.x < size.x,p.y < size.y,p.z < size.z else { return nil }
        return p.x+p.z*size.x+p.y*size.x*size.z
    }
}
