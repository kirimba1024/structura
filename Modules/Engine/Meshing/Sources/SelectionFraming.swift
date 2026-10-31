import WorldModel
import Foundation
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

    package static func search(_ candidates: [Candidate],bounds: BlockSelection,limit: Int = 1024) -> Search {
        var accepted: [Candidate] = [],addresses = Set<ColumnAddress>()
        for candidate in candidates {
            let next = addresses.union(columns(for: [candidate],bounds: bounds))
            if next.count <= limit { accepted.append(candidate); addresses = next }
        }
        return Search(candidates: accepted,columns: addresses)
    }

    package static func candidates(for bounds: BlockSelection,forward: SIMD3<Double>,visibleAspect: Double,tangent: Double,
                                   viewportAspect: Double? = nil,horizontalOffset: Double = 0) -> [Candidate] {
        let center = (bounds.lower.vector+bounds.upper.vector+1)/2
        let radius = simd_length(SIMD3<Double>(bounds.dimensions))/2
        let horizontal = max(0.1,tangent*max(0.1,visibleAspect))
        let middle = tangent*(viewportAspect ?? visibleAspect)*horizontalOffset
        let outer = max(abs(middle-horizontal),abs(middle+horizontal))
        let horizontalDistance = radius*sqrt(1+outer*outer)/horizontal
        let vertical = max(0.1,tangent)
        let verticalDistance = radius*sqrt(1+vertical*vertical)/vertical
        let distance = min(2048,max(horizontalDistance,verticalDistance)*1.15+1)
        let directions = [simd_normalize(forward)]+[15.0,35,60,-15].flatMap { pitch in
            (0..<8).map { index in
                let yaw = Double(index)*Double.pi/4,p = pitch*Double.pi/180
                return SIMD3(sin(yaw)*cos(p),-sin(p),cos(yaw)*cos(p))
            }
        }
        return directions.compactMap { direction in
            var position = center-direction*distance
            if middle != 0 {
                let side = simd_cross(direction,SIMD3<Double>(0,1,0))
                let right = simd_length_squared(side) > 1e-20 ? simd_normalize(side) : SIMD3<Double>(1,0,0)
                position -= right*(middle*distance)
            }
            guard CoordinateLimits.contains(position) else { return nil }
            return Candidate(position: position,forward: direction)
        }
    }

    package static func columns(for candidates: [Candidate],bounds: BlockSelection) -> Set<ColumnAddress> {
        let center = (bounds.lower.vector+bounds.upper.vector+1)/2
        var addresses = Set<ColumnAddress>()
        for candidate in candidates {
            let steps = max(1,Int(ceil(simd_length(center-candidate.position)/8)))
            for step in 0...steps {
                let point = candidate.position+(center-candidate.position)*(Double(step)/Double(steps))
                let address = ColumnAddress(x: Int(floor(point.x/16)),z: Int(floor(point.z/16)))
                addresses.insert(address); addresses.formUnion(address.neighbors)
            }
        }
        return addresses
    }

    package static func best(_ candidates: [Candidate],bounds: BlockSelection,columns: [ColumnAddress: ChunkColumn],visibility: (@Sendable (BlockPosition) -> Bool)? = nil,check: @Sendable () throws -> Void = {}) throws -> Result? {
        let center = (bounds.lower.vector+bounds.upper.vector+1)/2
        let half = SIMD3<Double>(bounds.dimensions)*0.42
        let probes = [center]+(0..<8).map { index in center+half*SIMD3(index & 1 == 0 ? -1 : 1,index & 2 == 0 ? -1 : 1,index & 4 == 0 ? -1 : 1) }
        func occupied(_ point: SIMD3<Double>) -> Bool? {
            guard let cell = try? BlockPosition.containing(point) else { return nil }
            if visibility?(cell) == false { return false }
            guard let column = columns[cell.column] else { return nil }
            let state = column.sections[cell.section]?.state(cell.x & 15,cell.y & 15,cell.z & 15) ?? .air
            return !state.isAir && !state.isOmitted && state.name != "minecraft:water" && state.name != "minecraft:lava"
        }
        var best: (result: Result,score: Double)?
        for (index,candidate) in candidates.enumerated() {
            try check()
            let offsets = [SIMD3<Double>.zero,SIMD3(0.2,0,0),SIMD3(-0.2,0,0),SIMD3(0,0.2,0),SIMD3(0,-0.2,0),SIMD3(0,0,0.2),SIMD3(0,0,-0.2)]
            let clearance = offsets.map { occupied(candidate.position+$0) }
            let clear = clearance.allSatisfy { $0 == false }
            var visible = 0,unknown = clearance.filter { $0 == nil }.count
            for probe in probes {
                let delta = probe-candidate.position,length = simd_length(delta)
                let steps = max(1,Int(ceil(length/0.35)))
                var blocked = false
                for step in 0..<steps {
                    let point = candidate.position+delta*(Double(step)/Double(steps))
                    guard let cell = try? BlockPosition.containing(point) else { blocked = true; break }
                    if bounds.contains(cell) { break }
                    let solid = occupied(point)
                    if solid == true { blocked = true; break }
                    if solid == nil { unknown += 1; blocked = true; break }
                }
                if !blocked { visible += 1 }
            }
            let preference = index == 0 ? 0 : 1-simd_dot(candidate.forward,candidates.first!.forward)
            let score = (clear ? 0.0 : 10_000)+Double(9-visible)*100+Double(unknown)*10+preference
            if best == nil || score < best!.score { best = (Result(camera: candidate,visibleProbes: visible,cameraClear: clear),score) }
        }
        return best?.result
    }
}
