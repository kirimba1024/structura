import Assets
import Foundation
import WorldModel

package struct SpatialReport: Codable, Sendable {
    package let size: [Int]
    package let knownCells: Int
    package let omittedCells: Int
    package let occupiedCells: Int
    package let exposedFaces: Int
    package let connectedComponents: Int
    package let largestComponent: Int
    package let enclosedAirVolumes: [Int]
    package let materials: [String: Int]
    package let entityRoots: Int
    package let blockEntities: Int
    package let connectivity: String
    package let placement: PlacementReport
    package let aesthetics: AestheticReport
    package init(
        size: [Int], knownCells: Int, omittedCells: Int, occupiedCells: Int, exposedFaces: Int, connectedComponents: Int, largestComponent: Int,
        enclosedAirVolumes: [Int], materials: [String: Int], entityRoots: Int, blockEntities: Int, connectivity: String, placement: PlacementReport,
        aesthetics: AestheticReport
    ) {
        self.size = size
        self.knownCells = knownCells
        self.omittedCells = omittedCells
        self.occupiedCells = occupiedCells
        self.exposedFaces = exposedFaces
        self.connectedComponents = connectedComponents
        self.largestComponent = largestComponent
        self.enclosedAirVolumes = enclosedAirVolumes
        self.materials = materials
        self.entityRoots = entityRoots
        self.blockEntities = blockEntities
        self.connectivity = connectivity
        self.placement = placement
        self.aesthetics = aesthetics
    }
}

package enum SpatialAnalysis {
    package static func report(
        _ value: BlockClipboard, colors: [String: SIMD3<Double>] = [:], guide: ResourceGuide? = nil, check: @Sendable () throws -> Void = {}
    ) throws -> SpatialReport {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value, check: check)
        let components = try VoxelComponents.label(grid.solid, size: value.size, connectivity: 6, check: check).sizes
        let air = try grid.air(check: check)
        let rooms = try VoxelComponents.label(air, size: value.size, connectivity: 6, known: grid.known, check: check).enclosedSizes
        let traits = value.palette.map { BlockTraits($0, guide: guide) }
        return try report(value, grid: grid, components: components, rooms: rooms, traits: traits, colors: colors, guide: guide, check: check)
    }

    package static func report(
        _ value: BlockClipboard, grid: VoxelGrid, components: [Int], rooms: [Int], traits: [BlockTraits], colors: [String: SIMD3<Double>],
        guide: ResourceGuide?, check: @Sendable () throws -> Void
    ) throws -> SpatialReport {
        var materials: [String: Int] = [:]
        var known = 0
        var occupied = 0
        var faces = 0
        for i in value.indices.indices {
            if i & 4095 == 0 { try check() }
            guard grid.known[i] else { continue }
            known += 1
            materials[value.palette[Int(value.indices[i])].identifier, default: 0] += 1
            if grid.solid[i] {
                occupied += 1
                for n in grid.neighbors(i) where n == nil || !grid.solid[n!] { faces += 1 }
            }
        }
        return SpatialReport(
            size: [value.size.x, value.size.y, value.size.z], knownCells: known,
            omittedCells: grid.known.count - known, occupiedCells: occupied, exposedFaces: faces,
            connectedComponents: components.count, largestComponent: components.max() ?? 0, enclosedAirVolumes: rooms.sorted(by: >), materials: materials,
            entityRoots: value.entities?.count ?? 0, blockEntities: value.objects.count,
            connectivity: "Six face neighbors; non-air occupied; omitted cells open the boundary",
            placement: try PlacementAnalysis.report(value, grid: grid, check: check),
            aesthetics: try AestheticAnalysis.report(value, grid: grid, components: components, traits: traits, colors: colors, check: check))
    }

    package static func morphology(_ value: BlockClipboard, radius: Int, dilate: Bool, material: BlockState, check: @Sendable () throws -> Void = {}) throws
        -> BlockClipboard
    {
        try check()
        try value.validate()
        guard (1...32).contains(radius) else { throw WorldError.invalid("Shape distance must be between 1 and 32 blocks") }
        guard !dilate || !material.isAir && !material.isOmitted else { throw WorldError.invalid("Expand requires a solid fill material") }
        let grid = try VoxelGrid(value, check: check)
        var distance = [Int16](repeating: .max, count: value.indices.count)
        var queue: [Int] = []
        var cursor = 0
        for i in distance.indices {
            if i & 4095 == 0 { try check() }
            if grid.solid[i] == dilate && grid.known[i] {
                distance[i] = 0
                queue.append(i)
            } else if !dilate && grid.neighbors(i).contains(where: { $0 == nil || !grid.known[$0!] }) {
                distance[i] = 1
                queue.append(i)
            }
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]
            cursor += 1
            guard distance[i] < radius else { continue }
            for n in grid.neighbors(i).compactMap({ $0 }) where grid.known[n] && distance[n] > distance[i] + 1 {
                distance[n] = distance[i] + 1
                queue.append(n)
            }
        }
        var palette = value.palette
        var indices = value.indices
        let replacement = dilate ? material : BlockState.air
        if !palette.contains(replacement) { palette.append(replacement) }
        let id = UInt32(palette.firstIndex(of: replacement)!)
        for i in indices.indices {
            if i & 4095 == 0 { try check() }
            if grid.known[i] && grid.solid[i] != dilate && distance[i] <= radius { indices[i] = id }
        }
        let objects = value.objects.filter { object in
            let p = object.position
            let i = p.x + p.z * value.size.x + p.y * value.size.x * value.size.z
            return indices[i] == value.indices[i]
        }
        let result = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: palette, indices: indices, objects: objects, entities: value.entities,
            entityScope: value.anchorScope)
        try result.validate()
        return result
    }

    package static func signedDistance(_ value: BlockClipboard, check: @Sendable () throws -> Void = {}) throws -> [Int32] {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value, check: check)
        var distance = [Int32](repeating: .max, count: value.indices.count)
        var queue: [Int] = []
        var cursor = 0
        for i in distance.indices {
            if i & 4095 == 0 { try check() }
            guard grid.known[i] else { continue }
            if grid.neighbors(i).contains(where: { n in n == nil || !grid.known[n!] || grid.solid[n!] != grid.solid[i] }) {
                distance[i] = 1
                queue.append(i)
            }
        }
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]
            cursor += 1
            for n in grid.neighbors(i).compactMap({ $0 }) where grid.known[n] && distance[n] > distance[i] + 1 {
                distance[n] = distance[i] + 1
                queue.append(n)
            }
        }
        return try distance.indices.map { i in
            if i & 4095 == 0 { try check() }
            return !grid.known[i] ? 0 : grid.solid[i] ? -distance[i] : distance[i]
        }
    }
}

package struct VoxelGrid {
    package let size: SIMD3<Int>
    package let known: [Bool]
    package let solid: [Bool]
    package init(_ value: BlockClipboard, check: @Sendable () throws -> Void = {}) rethrows {
        try check()
        size = value.size
        var known = [Bool](repeating: false, count: value.indices.count)
        var solid = known
        for i in value.indices.indices {
            if i & 4095 == 0 { try check() }
            known[i] = value.indices[i] != BlockClipboard.omitted
            solid[i] = known[i] && !value.palette[Int(value.indices[i])].isAir
        }
        self.known = known
        self.solid = solid
    }
    package func air(check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        try known.indices.map { i in
            if i & 4095 == 0 { try check() }
            return known[i] && !solid[i]
        }
    }
    package func neighbors(_ i: Int) -> [Int?] {
        let x = i % size.x
        let z = i / size.x % size.z
        let y = i / (size.x * size.z)
        let plane = size.x * size.z
        return [
            x > 0 ? i - 1 : nil, x + 1 < size.x ? i + 1 : nil, z > 0 ? i - size.x : nil, z + 1 < size.z ? i + size.x : nil,
            y > 0 ? i - plane : nil, y + 1 < size.y ? i + plane : nil,
        ]
    }
}
