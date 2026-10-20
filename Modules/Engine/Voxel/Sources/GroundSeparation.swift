import Assets
import WorldModel
import Foundation

package struct GroundSeparation: Sendable {
    package let value: BlockClipboard
    package let removed: Int
    package let preservedTerrain: Int

    package static func build(_ source: BlockClipboard,guide: ResourceGuide?,wallThickness: Int = 1,
                      keep: String = "",remove: String = "",origin: BlockPosition = BlockPosition.zero,
                      check: @Sendable () throws -> Void = {}) throws -> Self {
        try source.validate()
        guard source.indices.count <= 2_097_152,(1...4).contains(wallThickness) else {
            throw WorldError.invalid("Remove ground supports up to 2,097,152 cells and walls from 1 to 4 blocks")
        }
        let grid = try VoxelGrid(source,check: check)
        let types = source.palette.map { isLandscape($0,guide: guide) }
        let keepRule = keep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : try BlockExpression.predicate(keep)
        let removeRule = remove.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : try BlockExpression.predicate(remove)
        let objects = Dictionary(source.objects.map { ($0.position,$0) },uniquingKeysWith: { first,_ in first })
        var kept = [Bool](repeating: false,count: source.indices.count),forced = kept
        var terrain = kept
        for i in source.indices.indices {
            if i & 4095 == 0 { try check() }
            guard grid.solid[i] else { continue }
            let local = BlockPosition(x: i % source.size.x,y: i/(source.size.x*source.size.z),z: (i/source.size.x) % source.size.z)
            let point = origin+local
            let state = source.palette[Int(source.indices[i])]
            kept[i] = keepRule?.matches(state,at: point,object: objects[local]) ?? false
            forced[i] = !kept[i] && objects[local] == nil && (removeRule?.matches(state,at: point,object: nil) ?? false)
            terrain[i] = types[Int(source.indices[i])] || forced[i]
        }
        let construction = source.indices.indices.map { kept[$0] || grid.solid[$0] && !terrain[$0] }
        guard construction.contains(true) || !source.objects.isEmpty else {
            throw WorldError.invalid("No distinct building material was found. Add building details to the selection; natural stone alone cannot identify a building safely.")
        }
        var exterior = [Bool](repeating: false,count: grid.solid.count),queue: [Int] = [],cursor = 0
        for i in grid.solid.indices where !grid.solid[i] && grid.neighbors(i).contains(nil) {
            exterior[i] = true; queue.append(i)
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]; cursor += 1
            for n in grid.neighbors(i).compactMap({ $0 }) where !grid.solid[n] && !exterior[n] {
                exterior[n] = true; queue.append(n)
            }
        }
        var protected = construction
        for object in source.objects { if let i = BlockVolumeIndex.index(object.position,size: source.size) { protected[i] = true } }
        let timberTypes = source.palette.map { state in
            ["_log","_wood","_stem","_hyphae"].contains { state.name.hasSuffix($0) }
                || guide?.entry(state.name)?.tags.contains("minecraft:logs") == true
        }
        let timber = source.indices.map { $0 != BlockClipboard.omitted && timberTypes[Int($0)] }
        var beams = protected.indices.filter { protected[$0] },beamCursor = 0
        while beamCursor < beams.count {
            if beamCursor & 4095 == 0 { try check() }
            let i = beams[beamCursor]; beamCursor += 1
            for n in grid.neighbors(i).compactMap({ $0 }) where timber[n] && !protected[n] {
                protected[n] = true; beams.append(n)
            }
        }
        var seen = exterior
        for start in grid.solid.indices where !grid.solid[start] && !seen[start] {
            var room = [start],roomCursor = 0,touchesBuilding = false
            seen[start] = true
            while roomCursor < room.count {
                if roomCursor & 4095 == 0 { try check() }
                let i = room[roomCursor]; roomCursor += 1
                for n in grid.neighbors(i).compactMap({ $0 }) {
                    if construction[n] { touchesBuilding = true }
                    if !grid.solid[n] && !seen[n] { seen[n] = true; room.append(n) }
                }
            }
            if touchesBuilding { for i in room { protected[i] = true } }
        }
        var frontier = protected.indices.filter { protected[$0] }
        for _ in 0..<wallThickness {
            try check()
            var next: [Int] = []
            for i in frontier {
                for n in grid.neighbors(i).compactMap({ $0 }) where terrain[n] && !protected[n] {
                    protected[n] = true; next.append(n)
                }
            }
            frontier = next
        }
        for i in forced.indices where forced[i] { protected[i] = false }
        queue = []; cursor = 0
        var removed = [Bool](repeating: false,count: source.indices.count)
        for i in terrain.indices where terrain[i] && !protected[i] && (forced[i] || grid.neighbors(i).contains(nil)) {
            removed[i] = true; queue.append(i)
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]; cursor += 1
            for n in grid.neighbors(i).compactMap({ $0 }) where terrain[n] && !protected[n] && !removed[n] {
                removed[n] = true; queue.append(n)
            }
        }
        var indices = source.indices
        for i in indices.indices where removed[i] || !grid.solid[i] && exterior[i] { indices[i] = BlockClipboard.omitted }
        let result = BlockClipboard(dataVersion: source.dataVersion,size: source.size,palette: source.palette,indices: indices,
                                    objects: source.objects,entities: source.entities,entityScope: source.anchorScope)
        return Self(value: try result.compactingPalette(),removed: queue.count,
                    preservedTerrain: terrain.indices.filter { terrain[$0] && !removed[$0] }.count)
    }

    private static func isLandscape(_ state: BlockState,guide: ResourceGuide?) -> Bool {
        BlockTraits(state,guide: guide).landscape
    }
    package init(value: BlockClipboard, removed: Int, preservedTerrain: Int) {
        self.value = value
        self.removed = removed
        self.preservedTerrain = preservedTerrain
    }
}
