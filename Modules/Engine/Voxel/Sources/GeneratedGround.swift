import Foundation
import WorldModel

extension StructureGeneration {
    func ground(heights: [Float], seed: Int, check: @Sendable () throws -> Void) throws -> GenerationGeometry {
        let plane = size.x * size.z
        let flatSize = SIMD3(size.x, 1, size.z)
        let rounded = try VoxelMorphology.filledHoles(
            VoxelMorphology.closed(footprint, size: flatSize, radius: 2, check: check), size: flatSize, axes: [0, 2], check: check)
        let connected = try connectedFootprint(rounded, check: check)
        let outside = try VoxelMorphology.squaredDistances(to: connected.map { !$0 }, size: flatSize, check: check)
        let inside = try VoxelMorphology.squaredDistances(to: connected, size: flatSize, check: check)
        let field = connected.indices.map { connected[$0] ? 0.5 - sqrt(Double(outside[$0])) : sqrt(Double(inside[$0])) - 0.5 }
        let inradius = field.map { -$0 }.max() ?? 1
        let occupied = connected.indices.filter { connected[$0] }
        let centerX = occupied.reduce(0.0) { $0 + Double($1 % size.x) } / Double(occupied.count)
        let centerZ = occupied.reduce(0.0) { $0 + Double($1 / size.x) } / Double(occupied.count)
        func centerDistance(_ column: Int) -> Double {
            let dx = Double(column % size.x) - centerX
            let dz = Double(column / size.x) - centerZ
            return dx * dx + dz * dz
        }
        guard let root = occupied.filter({ field[$0] <= -inradius + 0.25 }).min(by: { centerDistance($0) < centerDistance($1) }) else {
            throw WorldError.invalid("Ground needs an interior footprint")
        }
        let rootX = Double(root % size.x)
        let rootZ = Double(root / size.x)
        let topRadius = Double(profile.clearance + profile.shellExtent + profile.rim)
        let bottom = Int(heights.enumerated().filter { connected[$0.offset] }.map(\.element).min() ?? 1) - profile.depth
        guard bottom >= 1 else { throw WorldError.invalid("The island tail extends beyond the captured height range; reduce the depth or height variation") }
        var mask = [Bool](repeating: false, count: protected.count)
        var excavation = mask
        var sections = [Int](repeating: 0, count: size.y)
        for column in connected.indices {
            if column & 1023 == 0 { try check() }
            let top = Int(heights[column].rounded(.down))
            guard top >= bottom else { continue }
            let x = column % size.x
            let z = column / size.x
            for y in bottom...top {
                let t = Double(top - y) / Double(max(1, top - bottom))
                let rise = min(1, t / 0.28)
                let fall = min(1, max(0, (t - 0.28) / 0.72))
                let smoothFall = fall * fall * fall * (fall * (fall * 6 - 15) + 10)
                let radius =
                    t <= 0.28
                    ? topRadius + Double(profile.bulge) * (1 - (1 - rise) * (1 - rise))
                    : topRadius + Double(profile.bulge) - (topRadius + Double(profile.bulge) + inradius - 0.75) * smoothFall
                let scale = 1 - 0.9 * smoothFall
                let shiftedX = rootX + (Double(x) - rootX + smoothFall * 1.5 * Self.noise(0, 0, 0, seed: seed)) / scale
                let shiftedZ = rootZ + (Double(z) - rootZ + smoothFall * 1.5 * Self.noise(13, 0, 7, seed: seed)) / scale
                let distance = sample(field, x: shiftedX, z: shiftedZ)
                let variation = sin(t * Double.pi) * Self.noise(Double(x), Double(y), Double(z), seed: seed)
                let index = column + y * plane
                mask[index] = distance <= radius + variation
                if mask[index] { sections[y] += 1 }
                excavation[index] = field[column] <= Double(profile.clearance) && !mask[index]
            }
        }
        if let neck = sections.firstIndex(where: { $0 >= 3 }), neck > bottom + 1 {
            for y in bottom..<(neck - 1) {
                try check()
                for column in connected.indices {
                    let i = column + y * plane
                    if mask[i] {
                        mask[i] = false
                        excavation[i] = field[column] <= Double(profile.clearance)
                    }
                }
            }
        }
        let distances = try VoxelMorphology.squaredDistances(to: mask.map { !$0 }, size: size, check: check)
        var result = GenerationGeometry(materials: [UInt32](repeating: BlockClipboard.omitted, count: mask.count))
        for i in mask.indices {
            if i & 4095 == 0 { try check() }
            guard mask[i] else {
                if excavation[i] { result.materials[i] = 0 }
                continue
            }
            let p = Self.position(i, size: size)
            let surface = p.y + 1 < size.y && !mask[i + plane]
            let patch = Self.noise(Double(p.x), Double(p.y), Double(p.z), seed: seed)
            let depth = Double(Int(heights[i % plane].rounded(.down)) - p.y)
            let soil = distances[i] <= Int64(profile.soil * profile.soil) && depth <= Double(profile.soil) + 1.5 + 1.25 * patch
            if surface && !protected[i + plane] && depth <= 1 + 0.75 * patch {
                result.materials[i] = 1
            } else if soil {
                result.materials[i] = patch > 0.55 ? 4 : 2
            } else {
                result.materials[i] = patch < -0.35 ? 5 : 3
            }
            result.groundCells += 1
        }
        return result
    }

    private func sample(_ field: [Double], x: Double, z: Double) -> Double {
        let x = min(Double(size.x - 1), max(0, x))
        let z = min(Double(size.z - 1), max(0, z))
        let x0 = Int(x)
        let z0 = Int(z)
        let x1 = min(size.x - 1, x0 + 1)
        let z1 = min(size.z - 1, z0 + 1)
        let u = x - Double(x0)
        let v = z - Double(z0)
        return (field[x0 + z0 * size.x] * (1 - u) + field[x1 + z0 * size.x] * u) * (1 - v)
            + (field[x0 + z1 * size.x] * (1 - u) + field[x1 + z1 * size.x] * u) * v
    }

    private func connectedFootprint(_ input: [Bool], check: @Sendable () throws -> Void) throws -> [Bool] {
        let flatSize = SIMD3(size.x, 1, size.z)
        var mask = zip(input, footprint).map { $0 || $1 }
        guard let start = mask.firstIndex(of: true) else { throw WorldError.invalid("Ground needs an occupied footprint") }
        var connected = [Bool](repeating: false, count: mask.count)
        var queue = [start]
        connected[start] = true
        var cursor = 0
        var bridges = 0
        while true {
            while cursor < queue.count {
                if cursor & 4095 == 0 { try check() }
                let i = queue[cursor]
                cursor += 1
                let x = i % size.x
                let z = i / size.x
                for neighbor in [x > 0 ? i - 1 : nil, x + 1 < size.x ? i + 1 : nil, z > 0 ? i - size.x : nil, z + 1 < size.z ? i + size.x : nil].compactMap({
                    $0
                })
                where mask[neighbor] && !connected[neighbor] {
                    connected[neighbor] = true
                    queue.append(neighbor)
                }
            }
            guard let next = mask.indices.first(where: { mask[$0] && !connected[$0] }) else { return mask }
            bridges += 1
            guard bridges <= 64 else { throw WorldError.invalid("Ground supports up to 64 disconnected footprint parts") }
            let nearest = try VoxelMorphology.nearestFeatures(connected, size: flatSize, check: check)
            let end = Int(nearest[next])
            var x = next % size.x
            var z = next / size.x
            let endX = end % size.x
            let endZ = end / size.x
            while x != endX || z != endZ {
                try check()
                let i = x + z * size.x
                mask[i] = true
                if x != endX { x += x < endX ? 1 : -1 } else { z += z < endZ ? 1 : -1 }
            }
            cursor = 0
        }
    }
}
