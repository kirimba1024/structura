package enum LightCoverage {
    package static func measure(_ lightSources: [Bool], air: [Bool], size: SIMD3<Int>, radius: Int, check: @Sendable () throws -> Void = {}) rethrows -> (
        lights: Int, covered: Int
    ) {
        try check()
        let lightIndices = try lightSources.indices.filter { index in
            if index & 4095 == 0 { try check() }
            return lightSources[index]
        }
        guard !lightIndices.isEmpty, air.contains(true) else { return (lightIndices.count, 0) }
        var offsets: [SIMD3<Int>] = []
        for dy in -radius...radius {
            for dz in -radius...radius {
                for dx in -radius...radius where dx * dx + dy * dy + dz * dz <= radius * radius {
                    offsets.append(SIMD3(dx, dy, dz))
                }
            }
        }
        if lightIndices.count * offsets.count > lightSources.count * 3 {
            let distances = try VoxelMorphology.squaredDistances(to: lightSources, size: size, check: check)
            let squaredRadius = Int64(radius * radius)
            let coveredCount = air.indices.reduce(0) { $0 + (air[$1] && distances[$1] <= squaredRadius ? 1 : 0) }
            return (lightIndices.count, coveredCount)
        }
        let layerSize = size.x * size.z
        var coveredAir = [Bool](repeating: false, count: air.count)
        var coveredCount = 0
        for light in lightIndices {
            try check()
            let sourcePosition = SIMD3(light % size.x, light / layerSize, light / size.x % size.z)
            for offset in offsets {
                let position = sourcePosition &+ offset
                guard position.x >= 0, position.y >= 0, position.z >= 0, position.x < size.x, position.y < size.y, position.z < size.z else { continue }
                let index = position.x + position.z * size.x + position.y * layerSize
                if air[index], !coveredAir[index] {
                    coveredAir[index] = true
                    coveredCount += 1
                }
            }
        }
        return (lightIndices.count, coveredCount)
    }
}
