import Foundation
import Voxel
import WorldModel
import simd

package enum SelectionFraming {
    package struct Candidate: Sendable {
        package let position: SIMD3<Double>
        package let forward: SIMD3<Double>
    }
    package struct Result: Sendable {
        package let camera: Candidate
        package let visibleProbes: Int
        package let cameraClear: Bool
    }
    package struct Search: Sendable {
        package let candidates: [Candidate]
        package let columns: Set<ColumnAddress>
    }

    package static func fit(
        for bounds: BlockSelection, forward: SIMD3<Double>, aspect: Double, tangent: Double,
        horizontal: ClosedRange<Double> = -0.9...0.9, vertical: ClosedRange<Double> = -0.9...0.9
    ) -> Candidate? {
        guard aspect.isFinite, aspect > 0, tangent.isFinite, tangent > 0,
            forward.x.isFinite, forward.y.isFinite, forward.z.isFinite, simd_length_squared(forward) > 1e-20,
            horizontal.lowerBound.isFinite, horizontal.upperBound.isFinite, horizontal.lowerBound < horizontal.upperBound,
            vertical.lowerBound.isFinite, vertical.upperBound.isFinite, vertical.lowerBound < vertical.upperBound
        else { return nil }
        let direction = simd_normalize(forward)
        let side = simd_cross(direction, SIMD3<Double>(0, 1, 0))
        let right = simd_length_squared(side) > 1e-20 ? simd_normalize(side) : SIMD3<Double>(1, 0, 0)
        let up = simd_cross(right, direction)
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        let middle = SIMD2((horizontal.lowerBound + horizontal.upperBound) / 2, (vertical.lowerBound + vertical.upperBound) / 2)
        let scale = SIMD2(tangent * aspect, tangent)
        var distance = 0.1
        for mask in 0..<8 {
            let point =
                SIMD3(
                    mask & 1 == 0 ? Double(bounds.lower.x) : Double(bounds.upper.x + 1),
                    mask & 2 == 0 ? Double(bounds.lower.y) : Double(bounds.upper.y + 1),
                    mask & 4 == 0 ? Double(bounds.lower.z) : Double(bounds.upper.z + 1)) - center
            let local = SIMD3(simd_dot(point, right), simd_dot(point, up), simd_dot(point, direction))
            distance = max(distance, 0.1 - local.z)
            for (axis, range) in [(0, horizontal), (1, vertical)] {
                distance = max(distance, (local[axis] / scale[axis] - range.upperBound * local.z) / (range.upperBound - middle[axis]))
                distance = max(distance, (range.lowerBound * local.z - local[axis] / scale[axis]) / (middle[axis] - range.lowerBound))
            }
        }
        let position = center - direction * distance - right * (middle.x * distance * scale.x) - up * (middle.y * distance * scale.y)
        guard CoordinateLimits.contains(position) else { return nil }
        return Candidate(position: position, forward: direction)
    }

    package static func search(_ candidates: [Candidate], bounds: BlockSelection, limit: Int = 1024) -> Search {
        var accepted: [Candidate] = []
        var addresses = Set<ColumnAddress>()
        for candidate in candidates {
            let next = addresses.union(columns(for: [candidate], bounds: bounds))
            if next.count <= limit {
                accepted.append(candidate)
                addresses = next
            }
        }
        return Search(candidates: accepted, columns: addresses)
    }

    package static func candidates(
        for bounds: BlockSelection, forward: SIMD3<Double>, visibleAspect: Double, tangent: Double,
        viewportAspect: Double? = nil, horizontalOffset: Double = 0
    ) -> [Candidate] {
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        let radius = simd_length(SIMD3<Double>(bounds.dimensions)) / 2
        let horizontal = max(0.1, tangent * max(0.1, visibleAspect))
        let middle = tangent * (viewportAspect ?? visibleAspect) * horizontalOffset
        let outer = max(abs(middle - horizontal), abs(middle + horizontal))
        let horizontalDistance = radius * sqrt(1 + outer * outer) / horizontal
        let vertical = max(0.1, tangent)
        let verticalDistance = radius * sqrt(1 + vertical * vertical) / vertical
        let distance = min(2048, max(horizontalDistance, verticalDistance) * 1.15 + 1)
        let directions =
            [simd_normalize(forward)]
            + [15.0, 35, 60, -15].flatMap { pitch in
                (0..<8).map { index in
                    let yaw = Double(index) * Double.pi / 4
                    let p = pitch * Double.pi / 180
                    return SIMD3(sin(yaw) * cos(p), -sin(p), cos(yaw) * cos(p))
                }
            }
        return directions.compactMap { direction in
            var position = center - direction * distance
            if middle != 0 {
                let side = simd_cross(direction, SIMD3<Double>(0, 1, 0))
                let right = simd_length_squared(side) > 1e-20 ? simd_normalize(side) : SIMD3<Double>(1, 0, 0)
                position -= right * (middle * distance)
            }
            guard CoordinateLimits.contains(position) else { return nil }
            return Candidate(position: position, forward: direction)
        }
    }

    package static func columns(for candidates: [Candidate], bounds: BlockSelection) -> Set<ColumnAddress> {
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        var addresses = Set<ColumnAddress>()
        for candidate in candidates {
            let steps = max(1, Int(ceil(simd_length(center - candidate.position) / 8)))
            for step in 0...steps {
                let point = candidate.position + (center - candidate.position) * (Double(step) / Double(steps))
                let address = ColumnAddress(x: Int(floor(point.x / 16)), z: Int(floor(point.z / 16)))
                addresses.insert(address)
                addresses.formUnion(address.neighbors)
            }
        }
        return addresses
    }

    package static func best(
        _ candidates: [Candidate], bounds: BlockSelection, columns: [ColumnAddress: ChunkColumn], visibility: (@Sendable (BlockPosition) -> Bool)? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> Result? {
        let center = (bounds.lower.vector + bounds.upper.vector + 1) / 2
        let half = SIMD3<Double>(bounds.dimensions) * 0.42
        let probes = [center] + (0..<8).map { index in center + half * SIMD3(index & 1 == 0 ? -1 : 1, index & 2 == 0 ? -1 : 1, index & 4 == 0 ? -1 : 1) }
        func occupied(_ cell: BlockPosition) -> Bool? {
            guard CoordinateLimits.contains(cell.vector) else { return nil }
            if visibility?(cell) == false { return false }
            guard let column = columns[cell.column] else { return nil }
            let state = column.sections[cell.section]?.state(cell.x & 15, cell.y & 15, cell.z & 15) ?? .air
            return !state.isAir && !state.isOmitted && !FluidKind.isPure(state)
        }
        var best: (result: Result, score: Double)?
        for (index, candidate) in candidates.enumerated() {
            try check()
            let offsets = [SIMD3<Double>.zero, SIMD3(0.2, 0, 0), SIMD3(-0.2, 0, 0), SIMD3(0, 0.2, 0), SIMD3(0, -0.2, 0), SIMD3(0, 0, 0.2), SIMD3(0, 0, -0.2)]
            let clearance = offsets.map { BlockPosition.containingIfValid(candidate.position + $0).flatMap(occupied) }
            let clear = clearance.allSatisfy { $0 == false }
            var visible = 0
            var unknown = clearance.filter { $0 == nil }.count
            for probe in probes {
                let delta = probe - candidate.position
                let length = simd_length(delta)
                if length == 0 {
                    visible += 1
                    continue
                }
                guard var traversal = VoxelRayTraversal(origin: candidate.position, direction: delta, maximumDistance: length) else { continue }
                var blocked = false
                while let next = traversal.next() {
                    try check()
                    let cell = next.position
                    if bounds.contains(cell) { break }
                    let solid = occupied(cell)
                    if solid == true {
                        blocked = true
                        break
                    }
                    if solid == nil {
                        unknown += 1
                        blocked = true
                        break
                    }
                }
                if !blocked { visible += 1 }
            }
            let preference = index == 0 ? 0 : 1 - simd_dot(candidate.forward, candidates.first!.forward)
            let score = (clear ? 0.0 : 10_000) + Double(9 - visible) * 100 + Double(unknown) * 10 + preference
            if best == nil || score < best!.score { best = (Result(camera: candidate, visibleProbes: visible, cameraClear: clear), score) }
        }
        return best?.result
    }
}
