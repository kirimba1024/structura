import WorldModel
import Foundation

package struct PlacementReport: Codable, Sendable {
    package let doors: Int
    package let omittedDoorApproaches: [[Int]]
    package let blockedDoorApproaches: [[Int]]
    package let enclosedOmittedVolumes: [Int]
    package init(doors: Int, omittedDoorApproaches: [[Int]], blockedDoorApproaches: [[Int]], enclosedOmittedVolumes: [Int]) {
        self.doors = doors
        self.omittedDoorApproaches = omittedDoorApproaches
        self.blockedDoorApproaches = blockedDoorApproaches
        self.enclosedOmittedVolumes = enclosedOmittedVolumes
    }
}

package enum PlacementAnalysis {
    package static func report(_ value: BlockClipboard,check: @Sendable () throws -> Void = {}) throws -> PlacementReport {
        try check()
        try value.validate()
        return try report(value,grid: VoxelGrid(value,check: check),check: check)
    }

    package static func report(_ value: BlockClipboard,grid: VoxelGrid,check: @Sendable () throws -> Void) throws -> PlacementReport {
        let pockets = try enclosedOmitted(grid,check: check)
        let doors = try doorApproaches(value,grid: grid,check: check)
        func points(_ values: Set<BlockPosition>) -> [[Int]] { values.map { [$0.x,$0.y,$0.z] }.sorted { $0.lexicographicallyPrecedes($1) } }
        return PlacementReport(doors: doors.count,omittedDoorApproaches: points(doors.missing),blockedDoorApproaches: points(doors.blocked),enclosedOmittedVolumes: pockets.map(\.count).sorted(by: >))
    }

    private static func doorApproaches(_ value: BlockClipboard,grid: VoxelGrid,check: @Sendable () throws -> Void) throws -> (count: Int,missing: Set<BlockPosition>,blocked: Set<BlockPosition>) {
        var doors = 0,missing: Set<BlockPosition> = [],blocked: Set<BlockPosition> = []
        for i in value.indices.indices {
            if i & 4095 == 0 { try check() }
            guard grid.known[i] else { continue }
            let state = value.palette[Int(value.indices[i])]
            guard state.name.hasSuffix("_door"),state.properties["half"] == "lower",let step = facing[state.properties["facing"] ?? ""] else { continue }
            doors += 1
            let p = position(i,size: value.size)
            for sign in [-1,1] { for distance in 1...2 { for y in 0...1 {
                let target = BlockPosition(x: p.x+step.x*sign*distance,y: p.y+y,z: p.z+step.z*sign*distance)
                guard let index = BlockVolumeIndex.index(target,size: value.size),grid.known[index] else { missing.insert(target); continue }
                if grid.solid[index] { blocked.insert(target) }
            } } }
        }
        return (doors,missing,blocked)
    }

    package static func enclosedOmitted(_ value: BlockClipboard,check: @Sendable () throws -> Void = {}) rethrows -> [[Int]] {
        try enclosedOmitted(VoxelGrid(value,check: check),check: check)
    }

    private static func enclosedOmitted(_ grid: VoxelGrid,check: @Sendable () throws -> Void) rethrows -> [[Int]] {
        var seen = [Bool](repeating: false,count: grid.known.count),result: [[Int]] = []
        for start in seen.indices {
            if start & 4095 == 0 { try check() }
            guard !seen[start] && !grid.known[start] else { continue }
            var queue = [start],cursor = 0,open = false; seen[start] = true
            while cursor < queue.count {
                if cursor & 4095 == 0 { try check() }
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

    package static func largestComponent(_ value: BlockClipboard,connectivity: Int = 26,check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        try ComponentFilter.keeping(value,maximumParts: 1,connectivity: connectivity,check: check)
    }

    package static func prepare(_ value: BlockClipboard,check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value,check: check)
        var replacement = [BlockState?](repeating: nil,count: value.indices.count)
        for pocket in try enclosedOmitted(value,check: check) { for index in pocket { replacement[index] = BlockState.air } }
        let nonconnecting = ["sign","torch","banner","ladder","lever","button","pressure_plate","carpet","rail","tripwire","trapdoor","door","slab","stairs","bed","flower_pot","campfire","lantern","skull","head"]
        for i in value.indices.indices {
            if i & 4095 == 0 { try check() }
            guard grid.known[i] else { continue }
            let state = value.palette[Int(value.indices[i])],p = position(i,size: value.size)
            if state.name == "minecraft:bedrock" { replacement[i] = BlockState(name: "minecraft:cobblestone",properties: [:]) }
            if state.name.hasSuffix("_pane") || state.name == "minecraft:iron_bars" {
                var properties = state.properties
                for (name,step) in facing where properties[name] != nil {
                    let neighbor = BlockVolumeIndex.index(BlockPosition(x: p.x+step.x,y: p.y,z: p.z+step.z),size: value.size)
                    let other = neighbor.flatMap { grid.known[$0] ? value.palette[Int(value.indices[$0])] : nil }
                    let connects = other.map { block in !block.isAir && !nonconnecting.contains { block.name.hasSuffix("_"+$0) || block.name == "minecraft:"+$0 } } ?? false
                    properties[name] = connects ? "true" : "false"
                }
                replacement[i] = BlockState(name: state.name,properties: properties)
            }
        }
        for point in try doorApproaches(value,grid: grid,check: check).missing {
            if let i = BlockVolumeIndex.index(point,size: value.size) { replacement[i] = BlockState.air }
        }
        return try replacing(value,states: replacement,check: check)
    }

    package static func replacing(_ value: BlockClipboard,states: [BlockState?],check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        try check()
        try value.validate()
        guard states.count == value.indices.count else { throw WorldError.invalid("Replacement states do not match the structure dimensions") }
        var palette = value.palette,indices = value.indices,lookup = Dictionary(uniqueKeysWithValues: value.palette.enumerated().map { ($0.element,UInt32($0.offset)) })
        for (i,state) in states.enumerated() {
            if i & 4095 == 0 { try check() }
            guard let state else { continue }
            if lookup[state] == nil { lookup[state] = UInt32(palette.count); palette.append(state) }
            indices[i] = lookup[state]!
        }
        let result = BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: palette,indices: indices,
            objects: value.objects.filter { object in BlockVolumeIndex.index(object.position,size: value.size).map { indices[$0] == value.indices[$0] } ?? false },entities: value.entities,entityScope: value.anchorScope)
        try result.validate(); return result
    }
    package static let facing = ["north":SIMD3(0,0,-1),"south":SIMD3(0,0,1),"east":SIMD3(1,0,0),"west":SIMD3(-1,0,0)]
    package static func position(_ i: Int,size: SIMD3<Int>) -> BlockPosition { BlockPosition(x: i%size.x,y: i/(size.x*size.z),z: i/size.x%size.z) }

}
