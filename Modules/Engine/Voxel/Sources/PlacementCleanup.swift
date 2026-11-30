import Formats
import Foundation
import WorldModel

package struct TrimmedClipboard: Sendable {
    package let value: BlockClipboard
    package let offset: BlockPosition
    package init(value: BlockClipboard, offset: BlockPosition) {
        self.value = value
        self.offset = offset
    }
}

package enum PlacementCleanup {
    package static func trim(_ value: BlockClipboard, check: @Sendable () throws -> Void = {}) throws -> TrimmedClipboard {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value, check: check)
        var lo = BlockPosition(x: value.size.x, y: value.size.y, z: value.size.z)
        var hi = BlockPosition(x: -1, y: -1, z: -1)
        func include(_ p: BlockPosition) {
            lo = BlockPosition(x: min(lo.x, p.x), y: min(lo.y, p.y), z: min(lo.z, p.z))
            hi = BlockPosition(x: max(hi.x, p.x), y: max(hi.y, p.y), z: max(hi.z, p.z))
        }
        for i in grid.solid.indices {
            if i & 4095 == 0 { try check() }
            if grid.solid[i] { include(PlacementAnalysis.position(i, size: value.size)) }
        }
        let roots = value.entities ?? []
        for entity in roots {
            try check()
            let position = try EntityTree.block(entity)
            if BlockVolumeIndex.index(position, size: value.size) != nil { include(position) }
        }
        guard hi.x >= 0 else {
            if !roots.isEmpty { return TrimmedClipboard(value: value, offset: .zero) }
            throw WorldError.invalid("The selection has no occupied blocks or creatures")
        }
        let bounds = BlockSelection(lo, hi)
        var indices: [UInt32] = []
        for y in lo.y...hi.y {
            for z in lo.z...hi.z {
                try check()
                let start = lo.x + z * value.size.x + y * value.size.x * value.size.z
                indices.append(contentsOf: value.indices[start..<(start + hi.x - lo.x + 1)])
            }
        }
        let objects = try value.objects.filter { bounds.contains($0.position) }.map { try $0.translated(by: .zero - lo, dataVersion: value.dataVersion) }
        let entities = try EntityTree.translated(value.entities ?? [], by: -lo.vector, dataVersion: value.dataVersion, scope: value.anchorScope)
        let trimmed = BlockClipboard(
            dataVersion: value.dataVersion, size: bounds.dimensions, palette: value.palette, indices: indices, objects: objects, entities: entities,
            entityScope: value.anchorScope)
        return TrimmedClipboard(value: try trimmed.compactingPalette(), offset: lo)
    }

    package static func prepare(_ value: BlockClipboard, check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value, check: check)
        var replacement = try PlacementAnalysis.airReplacements(value, grid: grid, check: check)
        for i in value.indices.indices {
            if i & 4095 == 0 { try check() }
            guard grid.known[i] else { continue }
            let state = value.palette[Int(value.indices[i])]
            let p = PlacementAnalysis.position(i, size: value.size)
            if state.name == "minecraft:bedrock" { replacement[i] = BlockState(name: "minecraft:cobblestone", properties: [:]) }
            if state.name.hasSuffix("_pane") || state.name == "minecraft:iron_bars", try JavaHorizontalConnections.isConnectable(state) {
                var properties = state.properties
                for direction in BlockDirection.horizontal where properties[direction.rawValue] != nil {
                    let name = direction.rawValue
                    let step = direction.vector
                    let neighbor = BlockVolumeIndex.index(BlockPosition(x: p.x + step.x, y: p.y, z: p.z + step.z), size: value.size)
                    guard let neighbor,
                        let other = replacement[neighbor] ?? (grid.known[neighbor] ? value.palette[Int(value.indices[neighbor])] : nil)
                    else { continue }
                    let connects = try JavaHorizontalConnections.connects(state, to: other, direction: direction, dataVersion: value.dataVersion)
                    properties[name] = connects ? "true" : "false"
                }
                replacement[i] = BlockState(name: state.name, properties: properties)
            }
        }
        return try PlacementAnalysis.replacing(value, states: replacement, check: check)
    }

    package static func cleanup(_ input: BlockClipboard, check: @Sendable () throws -> Void = {}) throws -> TrimmedClipboard {
        let trimmed = try trim(input, check: check)
        let value = try prepare(trimmed.value, check: check)
        let grid = try VoxelGrid(value, check: check)
        let closed = try boxFilter(boxFilter(grid.solid, size: value.size, dilate: true, check: check), size: value.size, dilate: false, check: check)
        var exterior = [Bool](repeating: false, count: closed.count)
        var queue: [Int] = []
        var cursor = 0
        for i in closed.indices {
            if i & 4095 == 0 { try check() }
            if !closed[i] && grid.neighbors(i).contains(where: { $0 == nil }) {
                exterior[i] = true
                queue.append(i)
            }
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]
            cursor += 1
            for n in grid.neighbors(i).compactMap({ $0 }) where !closed[n] && !exterior[n] {
                exterior[n] = true
                queue.append(n)
            }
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
        var scan = DoorwayScan(value, occupied: grid.solid)
        while let door = try scan.next(check: check) {
            for target in door.approaches {
                if let n = BlockVolumeIndex.index(target, size: value.size), !grid.solid[n] { indices[n] = air }
            }
        }
        let result = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: palette, indices: indices, objects: value.objects, entities: value.entities,
            entityScope: value.anchorScope)
        return TrimmedClipboard(value: try result.compactingPalette(), offset: trimmed.offset)
    }

    private static func boxFilter(_ input: [Bool], size: SIMD3<Int>, dilate: Bool, check: @Sendable () throws -> Void) throws -> [Bool] {
        var value = input
        let strides = [1, size.x * size.z, size.x]
        for axis in 0..<3 {
            var next = value
            for i in value.indices {
                if i & 4095 == 0 { try check() }
                let p = PlacementAnalysis.position(i, size: size)
                let coordinate = [p.x, p.y, p.z][axis]
                let left = coordinate == 0 ? true : value[i - strides[axis]]
                let right = coordinate + 1 == size[axis] ? true : value[i + strides[axis]]
                next[i] = dilate ? left || value[i] || right : left && value[i] && right
            }
            value = next
        }
        return value
    }
}
