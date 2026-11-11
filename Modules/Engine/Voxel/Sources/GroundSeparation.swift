import Assets
import Foundation
import WorldModel

package struct GroundSeparation: Sendable {
    package let value: BlockClipboard
    package let removed: Int
    package let preservedTerrain: Int

    package static func build(
        _ source: BlockClipboard, guide: ResourceGuide?, wallThickness: Int = 1,
        keep: String = "", remove: String = "", origin: BlockPosition = BlockPosition.zero, asCopy: Bool = true,
        check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try source.validate()
        guard source.indices.count <= 2_097_152, (1...4).contains(wallThickness) else {
            throw WorldError.invalid("Remove ground supports up to 2,097,152 cells and walls from 1 to 4 blocks")
        }
        let grid = try VoxelGrid(source, check: check)
        let landscapeStates = source.palette.map { isLandscape($0, guide: guide) }
        let keepRule = keep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : try BlockExpression.predicate(keep)
        let removeRule = remove.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : try BlockExpression.predicate(remove)
        let objectsByPosition = Dictionary(source.objects.map { ($0.position, $0) }, uniquingKeysWith: { first, _ in first })
        var keepMask = [Bool](repeating: false, count: source.indices.count)
        var forcedRemovalMask = keepMask
        var terrainMask = keepMask
        for index in source.indices.indices {
            if index & 4095 == 0 { try check() }
            guard grid.solid[index] else { continue }
            let localPosition = BlockPosition(x: index % source.size.x, y: index / (source.size.x * source.size.z), z: (index / source.size.x) % source.size.z)
            let worldPosition = origin + localPosition
            let state = source.palette[Int(source.indices[index])]
            keepMask[index] = keepRule?.matches(state, at: worldPosition, object: objectsByPosition[localPosition]) ?? false
            forcedRemovalMask[index] =
                !keepMask[index] && objectsByPosition[localPosition] == nil && (removeRule?.matches(state, at: worldPosition, object: nil) ?? false)
            terrainMask[index] = landscapeStates[Int(source.indices[index])] || forcedRemovalMask[index]
        }
        let buildingMask = source.indices.indices.map { keepMask[$0] || grid.solid[$0] && !terrainMask[$0] }
        guard buildingMask.contains(true) || !source.objects.isEmpty else {
            throw WorldError.invalid(
                "No distinct building material was found. Add building details to the selection; natural stone alone cannot identify a building safely.")
        }
        var exteriorAir = [Bool](repeating: false, count: grid.solid.count)
        var queue: [Int] = []
        var cursor = 0
        for index in grid.solid.indices where !grid.solid[index] && grid.neighbors(index).contains(nil) {
            exteriorAir[index] = true
            queue.append(index)
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let index = queue[cursor]
            cursor += 1
            for neighborIndex in grid.neighbors(index).compactMap({ $0 }) where !grid.solid[neighborIndex] && !exteriorAir[neighborIndex] {
                exteriorAir[neighborIndex] = true
                queue.append(neighborIndex)
            }
        }
        var protectedCells = buildingMask
        for object in source.objects { if let index = BlockVolumeIndex.index(object.position, size: source.size) { protectedCells[index] = true } }
        let timberStates = source.palette.map { state in
            ["_log", "_wood", "_stem", "_hyphae"].contains { state.name.hasSuffix($0) }
                || guide?.entry(state.name)?.tags.contains("minecraft:logs") == true
        }
        let timberMask = source.indices.map { $0 != BlockClipboard.omitted && timberStates[Int($0)] }
        var timberQueue = protectedCells.indices.filter { protectedCells[$0] }
        var timberCursor = 0
        while timberCursor < timberQueue.count {
            if timberCursor & 4095 == 0 { try check() }
            let index = timberQueue[timberCursor]
            timberCursor += 1
            for neighborIndex in grid.neighbors(index).compactMap({ $0 }) where timberMask[neighborIndex] && !protectedCells[neighborIndex] {
                protectedCells[neighborIndex] = true
                timberQueue.append(neighborIndex)
            }
        }
        var visitedAir = exteriorAir
        for start in grid.solid.indices where !grid.solid[start] && !visitedAir[start] {
            var roomCells = [start]
            var roomCursor = 0
            var touchesBuilding = false
            visitedAir[start] = true
            while roomCursor < roomCells.count {
                if roomCursor & 4095 == 0 { try check() }
                let index = roomCells[roomCursor]
                roomCursor += 1
                for neighborIndex in grid.neighbors(index).compactMap({ $0 }) {
                    if buildingMask[neighborIndex] { touchesBuilding = true }
                    if !grid.solid[neighborIndex] && !visitedAir[neighborIndex] {
                        visitedAir[neighborIndex] = true
                        roomCells.append(neighborIndex)
                    }
                }
            }
            if touchesBuilding { for index in roomCells { protectedCells[index] = true } }
        }
        var frontier = protectedCells.indices.filter { protectedCells[$0] }
        for _ in 0..<wallThickness {
            try check()
            var nextFrontier: [Int] = []
            for index in frontier {
                for neighborIndex in grid.neighbors(index).compactMap({ $0 }) where terrainMask[neighborIndex] && !protectedCells[neighborIndex] {
                    protectedCells[neighborIndex] = true
                    nextFrontier.append(neighborIndex)
                }
            }
            frontier = nextFrontier
        }
        for index in forcedRemovalMask.indices where forcedRemovalMask[index] { protectedCells[index] = false }
        queue = []
        cursor = 0
        var removedMask = [Bool](repeating: false, count: source.indices.count)
        for index in terrainMask.indices where terrainMask[index] && !protectedCells[index] && (forcedRemovalMask[index] || grid.neighbors(index).contains(nil))
        {
            removedMask[index] = true
            queue.append(index)
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let index = queue[cursor]
            cursor += 1
            for neighborIndex in grid.neighbors(index).compactMap({ $0 })
            where terrainMask[neighborIndex] && !protectedCells[neighborIndex] && !removedMask[neighborIndex] {
                removedMask[neighborIndex] = true
                queue.append(neighborIndex)
            }
        }
        var palette = source.palette
        if !asCopy, !palette.contains(.air) { palette.append(.air) }
        let removedState = asCopy ? BlockClipboard.omitted : UInt32(palette.firstIndex(of: .air)!)
        var indices = source.indices
        for index in indices.indices {
            if removedMask[index] {
                indices[index] = removedState
            } else if asCopy, !grid.solid[index], exteriorAir[index] {
                indices[index] = BlockClipboard.omitted
            }
        }
        let result = BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: palette, indices: indices,
            objects: source.objects, entities: source.entities, entityScope: source.anchorScope)
        return Self(
            value: try result.compactingPalette(), removed: queue.count,
            preservedTerrain: terrainMask.indices.filter { terrainMask[$0] && !removedMask[$0] }.count)
    }

    private static func isLandscape(_ state: BlockState, guide: ResourceGuide?) -> Bool {
        BlockTraits(state, guide: guide).landscape
    }
    package init(value: BlockClipboard, removed: Int, preservedTerrain: Int) {
        self.value = value
        self.removed = removed
        self.preservedTerrain = preservedTerrain
    }
}
