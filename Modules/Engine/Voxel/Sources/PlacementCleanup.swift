import Formats
import WorldModel
import Foundation

package struct TrimmedClipboard: Sendable {
    package let value: BlockClipboard
    package let offset: BlockPosition
    package init(value: BlockClipboard, offset: BlockPosition) {
        self.value = value
        self.offset = offset
    }
}

package enum PlacementCleanup {
    package static func trim(_ value: BlockClipboard,check: @Sendable () throws -> Void = {}) throws -> TrimmedClipboard {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value,check: check)
        var lo = BlockPosition(x: value.size.x,y: value.size.y,z: value.size.z),hi = BlockPosition(x: -1,y: -1,z: -1)
        func include(_ p: BlockPosition) {
            lo = BlockPosition(x: min(lo.x,p.x),y: min(lo.y,p.y),z: min(lo.z,p.z))
            hi = BlockPosition(x: max(hi.x,p.x),y: max(hi.y,p.y),z: max(hi.z,p.z))
        }
        for i in grid.solid.indices {
            if i & 4095 == 0 { try check() }
            if grid.solid[i] { include(PlacementAnalysis.position(i,size: value.size)) }
        }
        for entity in value.entities ?? [] { try check(); include(try EntityTree.block(entity)) }
        guard hi.x >= 0 else { throw WorldError.invalid("The selection has no occupied blocks or creatures") }
        let bounds = BlockSelection(lo,hi)
        guard lo.x >= 0,lo.y >= 0,lo.z >= 0,hi.x < value.size.x,hi.y < value.size.y,hi.z < value.size.z else { throw WorldError.invalid("Entities outside the structure cannot be trimmed") }
        var indices: [UInt32] = []
        for y in lo.y...hi.y { for z in lo.z...hi.z {
            try check()
            let start = lo.x+z*value.size.x+y*value.size.x*value.size.z
            indices.append(contentsOf: value.indices[start..<(start+hi.x-lo.x+1)])
        } }
        let objects = try value.objects.filter { bounds.contains($0.position) }.map { try $0.translated(by: .zero-lo,dataVersion: value.dataVersion) }
        let entities = try EntityTree.translated(value.entities ?? [],by: -lo.vector,dataVersion: value.dataVersion,scope: value.anchorScope)
        let trimmed = BlockClipboard(dataVersion: value.dataVersion,size: bounds.dimensions,palette: value.palette,indices: indices,objects: objects,entities: entities,entityScope: value.anchorScope)
        return TrimmedClipboard(value: try trimmed.compactingPalette(),offset: lo)
    }

    package static func cleanup(_ input: BlockClipboard,check: @Sendable () throws -> Void = {}) throws -> TrimmedClipboard {
        let trimmed = try trim(input,check: check),value = try PlacementAnalysis.prepare(trimmed.value,check: check),grid = try VoxelGrid(value,check: check)
        let closed = try boxFilter(boxFilter(grid.solid,size: value.size,dilate: true,check: check),size: value.size,dilate: false,check: check)
        var exterior = [Bool](repeating: false,count: closed.count),queue: [Int] = [],cursor = 0
        for i in closed.indices {
            if i & 4095 == 0 { try check() }
            if !closed[i] && grid.neighbors(i).contains(where: { $0 == nil }) { exterior[i] = true; queue.append(i) }
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]; cursor += 1
            for n in grid.neighbors(i).compactMap({ $0 }) where !closed[n] && !exterior[n] { exterior[n] = true; queue.append(n) }
        }
        let holes = closed.indices.map { !closed[$0] && !exterior[$0] }
        var indices = value.indices
        for i in indices.indices {
            if i & 4095 == 0 { try check() }
            guard grid.known[i] && !grid.solid[i] else { continue }
            let interior = holes[i] || closed[i] && grid.neighbors(i).contains { $0.map { holes[$0] } ?? false }
            if !interior { indices[i] = BlockClipboard.omitted }
        }
        var palette = value.palette
        if !palette.contains(BlockState.air) { palette.append(BlockState.air) }
        let air = UInt32(palette.firstIndex(of: BlockState.air)!)
        for i in indices.indices {
            if i & 4095 == 0 { try check() }
            guard grid.solid[i] else { continue }
            let state = value.palette[Int(value.indices[i])]
            guard state.name.hasSuffix("_door"),state.properties["half"] == "lower",let facing = PlacementAnalysis.facing[state.properties["facing"] ?? ""] else { continue }
            let p = PlacementAnalysis.position(i,size: value.size)
            for sign in [-1,1] { for step in 1...2 { for dy in 0...1 {
                let target = BlockPosition(x: p.x+facing.x*sign*step,y: p.y+dy,z: p.z+facing.z*sign*step)
                if let n = BlockVolumeIndex.index(target,size: value.size),!grid.solid[n] { indices[n] = air }
            } } }
        }
        let result = BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: palette,indices: indices,objects: value.objects,entities: value.entities,entityScope: value.anchorScope)
        return TrimmedClipboard(value: try result.compactingPalette(),offset: trimmed.offset)
    }

    private static func boxFilter(_ input: [Bool],size: SIMD3<Int>,dilate: Bool,check: @Sendable () throws -> Void) throws -> [Bool] {
        var value = input
        let strides = [1,size.x*size.z,size.x]
        for axis in 0..<3 {
            var next = value
            for i in value.indices {
                if i & 4095 == 0 { try check() }
                let p = PlacementAnalysis.position(i,size: size),coordinate = [p.x,p.y,p.z][axis]
                let left = coordinate == 0 ? true : value[i-strides[axis]]
                let right = coordinate+1 == size[axis] ? true : value[i+strides[axis]]
                next[i] = dilate ? left || value[i] || right : left && value[i] && right
            }
            value = next
        }
        return value
    }
}
