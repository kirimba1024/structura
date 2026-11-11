import Assets
import Foundation
import WorldModel

package struct AestheticReport: Codable, Sendable {
    package let boundingBoxFill: Double
    package let roofLevels: Int
    package let aspect: Double
    package let flatWallShare: Double
    package let runP95: Double
    package let longestRun: Int
    package let runOverSevenShare: Double
    package let materialCount: Int
    package let topThreeMaterialShares: [Double]
    package let floatingBlocks: Int
    package let floatingShare: Double
    package let whiskerColumns: Int
    package let debrisComponents: Int
    package let largestComponentShare: Double
    package let leaves: Int
    package let logs: Int
    package let cutFaces: Int
    package let flags: [String]
    package var paletteColour: PaletteColourReport? = nil
    package init(
        boundingBoxFill: Double, roofLevels: Int, aspect: Double, flatWallShare: Double, runP95: Double, longestRun: Int, runOverSevenShare: Double,
        materialCount: Int, topThreeMaterialShares: [Double], floatingBlocks: Int, floatingShare: Double, whiskerColumns: Int, debrisComponents: Int,
        largestComponentShare: Double, leaves: Int, logs: Int, cutFaces: Int, flags: [String], paletteColour: PaletteColourReport? = nil
    ) {
        self.boundingBoxFill = boundingBoxFill
        self.roofLevels = roofLevels
        self.aspect = aspect
        self.flatWallShare = flatWallShare
        self.runP95 = runP95
        self.longestRun = longestRun
        self.runOverSevenShare = runOverSevenShare
        self.materialCount = materialCount
        self.topThreeMaterialShares = topThreeMaterialShares
        self.floatingBlocks = floatingBlocks
        self.floatingShare = floatingShare
        self.whiskerColumns = whiskerColumns
        self.debrisComponents = debrisComponents
        self.largestComponentShare = largestComponentShare
        self.leaves = leaves
        self.logs = logs
        self.cutFaces = cutFaces
        self.flags = flags
        self.paletteColour = paletteColour
    }
}

package enum AestheticAnalysis {
    package static func report(
        _ value: BlockClipboard, colors: [String: SIMD3<Double>] = [:], guide: ResourceGuide? = nil, check: @Sendable () throws -> Void = {}
    ) throws -> AestheticReport {
        try check()
        try value.validate()
        let grid = try VoxelGrid(value, check: check)
        let components = try VoxelComponents.label(grid.solid, size: value.size, connectivity: 6, check: check).sizes
        let traits = value.palette.map { BlockTraits($0, guide: guide) }
        return try report(value, grid: grid, components: components, traits: traits, colors: colors, check: check)
    }

    package static func report(
        _ value: BlockClipboard, grid: VoxelGrid, components: [Int], traits: [BlockTraits], colors: [String: SIMD3<Double>], check: @Sendable () throws -> Void
    ) throws -> AestheticReport {
        let size = value.size
        let occupied = grid.solid.filter { $0 }.count
        let total = Double(max(1, occupied))
        var low = size
        var high = SIMD3<Int>(repeating: -1)
        var heights = [Int](repeating: -1, count: size.x * size.z)
        var counts: [String: Int] = [:]
        var leaves = 0
        var logs = 0
        var faces = [Int](repeating: 0, count: 6)
        for i in grid.solid.indices {
            if i & 4095 == 0 { try check() }
            guard grid.solid[i] else { continue }
            let p = PlacementAnalysis.position(i, size: size)
            let v = SIMD3(p.x, p.y, p.z)
            let state = Int(value.indices[i])
            let name = value.palette[state].name
            low = SIMD3(min(low.x, v.x), min(low.y, v.y), min(low.z, v.z))
            high = SIMD3(max(high.x, v.x), max(high.y, v.y), max(high.z, v.z))
            heights[p.x + p.z * size.x] = max(heights[p.x + p.z * size.x], p.y)
            counts[name, default: 0] += 1
            if traits[state].leaves { leaves += 1 }
            if traits[state].log { logs += 1 }
            for axis in 0..<3 {
                if v[axis] == 0 { faces[axis * 2] += 1 }
                if v[axis] == size[axis] - 1 { faces[axis * 2 + 1] += 1 }
            }
        }
        var seen: [Bool]
        var wall = 0
        for axis in [0, 2] {
            seen = [Bool](repeating: false, count: grid.solid.count)
            for start in seen.indices {
                if start & 4095 == 0 { try check() }
                guard grid.solid[start] && !seen[start] else { continue }
                var queue = [start]
                var cursor = 0
                seen[start] = true
                while cursor < queue.count {
                    if cursor & 4095 == 0 { try check() }
                    let i = queue[cursor]
                    cursor += 1
                    for (direction, candidate) in grid.neighbors(i).enumerated() {
                        if axis == 0 && direction < 2 || axis == 2 && (2...3).contains(direction) { continue }
                        if let n = candidate, grid.solid[n], !seen[n] {
                            seen[n] = true
                            queue.append(n)
                        }
                    }
                }
                if queue.count >= 16 { wall = max(wall, queue.count) }
            }
        }
        var runs: [Int] = []
        var whiskers = 0
        for axis in 0..<2 {
            let rows = axis == 0 ? size.z : size.x
            let columns = axis == 0 ? size.x : size.z
            for row in 0..<rows {
                var length = 0
                var previous = -1
                for column in 0..<columns {
                    if column & 4095 == 0 { try check() }
                    let h = heights[axis == 0 ? column + row * size.x : row + column * size.x]
                    if h >= 0 && h == previous {
                        length += 1
                    } else {
                        if length > 1 { runs.append(length) }
                        length = h >= 0 ? 1 : 0
                    }
                    previous = h
                }
                if length > 1 { runs.append(length) }
            }
        }
        for z in 0..<size.z {
            for x in 0..<size.x {
                if x & 255 == 0 { try check() }
                guard heights[x + z * size.x] >= 0 else { continue }
                var neighbors = 0
                for dz in -1...1 {
                    for dx in -1...1 where dx != 0 || dz != 0 {
                        if x + dx >= 0, x + dx < size.x, z + dz >= 0, z + dz < size.z, heights[x + dx + (z + dz) * size.x] >= 0 { neighbors += 1 }
                    }
                }
                if neighbors < 3 { whiskers += 1 }
            }
        }
        runs.sort()
        if runs.isEmpty { runs = [0] }
        let percentile = Double(runs.count - 1) * 0.95
        let lower = Int(floor(percentile))
        let upper = Int(ceil(percentile))
        let p95 = Double(runs[lower]) + (Double(runs[upper] - runs[lower])) * (percentile - Double(lower))
        let span = high &- low &+ SIMD3(repeating: 1)
        let fill = occupied == 0 ? 0 : Double(occupied) / Double(span.x * span.y * span.z)
        let levels = Set(heights.filter { $0 >= 0 }).count
        let dominance = Double(counts.values.max() ?? 0) / total
        let largest = Double(components.max() ?? 0) / total
        let debris = components.filter { $0 < 8 }.count
        let areas = [size.y * size.z, size.y * size.z, size.x * size.z, size.x * size.z, size.x * size.y, size.x * size.y]
        var flags: [String] = []
        if fill > 0.7 && levels <= 4 { flags.append("Box-like silhouette") }
        if Double(wall) / total > 0.15 { flags.append("Large flat wall") }
        if dominance > 0.8 { flags.append("One material dominates") }
        if counts.count > 60 && dominance < 0.25 { flags.append("Many small material groups") }
        if leaves > 40 && logs * 12 < leaves { flags.append("Leaves greatly outnumber logs") }
        if debris > 40 { flags.append("Many small disconnected parts") }
        if largest < 0.5 { flags.append("Scattered mass") }
        let support =
            components.count < 2
            ? VoxelSupport(occupied: occupied, supported: occupied)
            : try VoxelSupport.measure(grid.solid, size: size, check: check)
        return AestheticReport(
            boundingBoxFill: fill, roofLevels: levels, aspect: occupied == 0 ? 0 : Double(max(span.x, span.z)) / Double(max(1, min(span.x, span.z))),
            flatWallShare: Double(wall) / total, runP95: p95, longestRun: runs.last!,
            runOverSevenShare: Double(runs.filter { $0 > 7 }.count) / Double(runs.count),
            materialCount: counts.count, topThreeMaterialShares: Array(counts.values.sorted(by: >).prefix(3)).map { Double($0) / total },
            floatingBlocks: support.floating,
            floatingShare: support.floatingShare, whiskerColumns: whiskers, debrisComponents: debris, largestComponentShare: largest, leaves: leaves,
            logs: logs,
            cutFaces: zip(faces, areas).filter { Double($0) / Double($1) > 0.15 }.count, flags: flags,
            paletteColour: PaletteColourReport.measure(value, colors: colors))
    }
}
