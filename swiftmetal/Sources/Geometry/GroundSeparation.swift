import Foundation

struct GroundSeparation: Sendable {
    let value: BlockClipboard
    let removed: Int
    let preservedTerrain: Int

    static func build(_ source: BlockClipboard,guide: ResourceGuide?,wallThickness: Int = 1,
                      check: @Sendable () throws -> Void = {}) throws -> Self {
        try source.validate()
        guard source.indices.count <= 2_097_152,(1...4).contains(wallThickness) else {
            throw WorldError.invalid("Remove ground supports up to 2,097,152 cells and walls from 1 to 4 blocks")
        }
        let grid = VoxelGrid(source)
        let types = source.palette.map { isLandscape($0,guide: guide) }
        let terrain = source.indices.map { $0 != BlockClipboard.omitted && types[Int($0)] }
        let construction = source.indices.indices.map { grid.solid[$0] && !terrain[$0] }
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
        for object in source.objects { if let i = PlacementAnalysis.index(object.position,size: source.size) { protected[i] = true } }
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
        queue = []; cursor = 0
        var removed = [Bool](repeating: false,count: source.indices.count)
        for i in terrain.indices where terrain[i] && !protected[i] && grid.neighbors(i).contains(nil) {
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
                                    objects: source.objects,entities: source.entities)
        return Self(value: try result.compactingPalette(),removed: queue.count,
                    preservedTerrain: terrain.indices.filter { terrain[$0] && !removed[$0] }.count)
    }

    private static func isLandscape(_ state: BlockState,guide: ResourceGuide?) -> Bool {
        let natural: Set<String> = ["stone","deepslate","granite","diorite","andesite","tuff","calcite","dirt","coarse_dirt","rooted_dirt","grass_block","podzol","mycelium","mud","clay","sand","red_sand","gravel","bedrock","netherrack","end_stone","soul_sand","soul_soil","basalt","blackstone","snow","snow_block","ice","packed_ice","blue_ice","water","lava","short_grass","tall_grass","fern","large_fern","dead_bush","seagrass","tall_seagrass","kelp","kelp_plant","vine","glow_lichen"]
        let name = state.name.minecraftPath
        if natural.contains(name) || name.hasSuffix("_ore") { return true }
        let tags = guide?.entry(state.name)?.tags ?? []
        return tags.contains { ["minecraft:leaves","minecraft:logs","minecraft:flowers","minecraft:base_stone_overworld","minecraft:base_stone_nether","minecraft:dirt","minecraft:sand","minecraft:snow"].contains($0) }
    }
}
