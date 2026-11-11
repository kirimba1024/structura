import Foundation
import WorldModel

extension StructureGeneration {
    func dome(heights: [Float], seed: Int, check: @Sendable () throws -> Void) throws -> GenerationGeometry {
        let plane = size.x * size.z
        let fit = protected.indices.map { protected[$0] && Float($0 / plane) > heights[$0 % plane] }
        let rounded = try VoxelMorphology.closed(fit, size: size, radius: 2, check: check)
        let core = try vaulted(zip(fit, rounded).map { $0 || $1 }, check: check)
        let distances = try VoxelMorphology.squaredDistances(to: core, size: size, check: check)
        var interior = [Bool](repeating: false, count: protected.count)
        for i in interior.indices {
            if i & 4095 == 0 { try check() }
            let p = Self.position(i, size: size)
            let clearance = Double(profile.clearance) + 0.5 + 0.35 * (1 + Self.noise(Double(p.x), Double(p.y), Double(p.z), seed: seed))
            interior[i] = Double(distances[i]) <= clearance * clearance
        }
        interior = try VoxelMorphology.filledHoles(interior, size: size, check: check)
        let innerShell = try shellVolume(interior, radius: profile.glassThickness, check: check)
        let outerStart = try profile.glassLayers == 2 ? shellVolume(interior, radius: profile.glassThickness + profile.glassGap, check: check) : innerShell
        let outerEnd = try profile.glassLayers == 2 ? shellVolume(interior, radius: profile.shellExtent, check: check) : innerShell
        var footprint = [Bool](repeating: false, count: plane)
        var result = GenerationGeometry(materials: [UInt32](repeating: BlockClipboard.omitted, count: interior.count))
        for i in interior.indices {
            if i & 4095 == 0 { try check() }
            let y = i / plane
            let column = i % plane
            let shell = innerShell[i] && !interior[i] || profile.glassLayers == 2 && outerEnd[i] && !outerStart[i]
            if outerEnd[i] { footprint[column] = true }
            guard Float(y) > heights[column] else { continue }
            if interior[i] {
                result.materials[i] = 0
                result.interiorCells += 1
            } else if shell {
                result.materials[i] = 6
                result.glassCells += 1
            }
        }
        let lowest = Int(heights.enumerated().filter { footprint[$0.offset] }.map(\.element).min() ?? 1) - 1
        guard lowest >= 1 else { throw WorldError.invalid("The dome foundation extends beyond the captured height range; reduce the height variation") }
        for column in footprint.indices where footprint[column] {
            if column & 1023 == 0 { try check() }
            let top = Int(heights[column].rounded(.down))
            for y in lowest...top {
                result.materials[column + y * plane] = y == top ? 1 : 2
                result.groundCells += 1
            }
        }
        return result
    }

    private func vaulted(_ core: [Bool], check: @Sendable () throws -> Void) throws -> [Bool] {
        let plane = size.x * size.z
        var tops = [Int](repeating: -1, count: plane)
        for i in core.indices {
            if i & 4095 == 0 { try check() }
            if core[i] { tops[i % plane] = i / plane }
        }
        let depth = try VoxelMorphology.squaredDistances(to: tops.map { $0 < 0 }, size: SIMD3(size.x, 1, size.z), check: check)
        let inradius = sqrt(Double(depth.max() ?? 1))
        let height = min(4, Double(profile.clearance) * 1.25, max(0, (inradius - 1) * 0.65))
        let radius = min(8, max(2, profile.clearance * 2))
        var nearby = tops
        for axis in [0, 2] {
            let stride = axis == 0 ? 1 : size.x
            let length = size[axis]
            var next = nearby
            for column in tops.indices {
                if column & 1023 == 0 { try check() }
                let coordinate = axis == 0 ? column % size.x : column / size.x
                let start = column - coordinate * stride
                for p in max(0, coordinate - radius)...min(length - 1, coordinate + radius) {
                    next[column] = max(next[column], nearby[start + p * stride])
                }
            }
            nearby = next
        }
        var result = core
        for column in tops.indices where tops[column] >= 0 {
            if column & 1023 == 0 { try check() }
            let t = min(1, max(0, (sqrt(Double(depth[column])) - 1) / max(1, inradius - 1)))
            let shoulder = min(6, Double(nearby[column] - tops[column]))
            let lift = height * sin(t * Double.pi * 0.5) + shoulder - shoulder * shoulder / 12
            let top = tops[column]
            let raised = min(size.y - 1, top + Int(lift.rounded()))
            guard raised > top else { continue }
            for y in (top + 1)...raised { result[column + y * plane] = true }
        }
        return result
    }

    private func shellVolume(_ mask: [Bool], radius: Int, check: @Sendable () throws -> Void) rethrows -> [Bool] {
        var input = mask
        var lines = 0
        for axis in [0, 2, 1] {
            try check()
            let length = size[axis]
            let stride = [1, size.x * size.z, size.x][axis]
            var output = [Bool](repeating: false, count: mask.count)
            for y in 0..<(axis == 1 ? 1 : size.y) {
                for z in 0..<(axis == 2 ? 1 : size.z) {
                    for x in 0..<(axis == 0 ? 1 : size.x) {
                        if lines & 255 == 0 { try check() }
                        lines += 1
                        let start = x + z * size.x + y * size.x * size.z
                        var count = 0
                        for p in 0...min(radius, length - 1) where input[start + p * stride] { count += 1 }
                        for p in 0..<length {
                            if p & 4095 == 0 { try check() }
                            output[start + p * stride] = count > 0
                            if p >= radius, input[start + (p - radius) * stride] { count -= 1 }
                            if p + radius + 1 < length, input[start + (p + radius + 1) * stride] { count += 1 }
                        }
                    }
                }
            }
            input = output
        }
        return input
    }
}
