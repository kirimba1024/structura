import Meshing
import WorldModel
import Foundation
import Synchronization
import simd

package final class EntityColumnIndex: Sendable {
    private struct Bounds { let lower: SIMD3<Double>; let upper: SIMD3<Double> }
    private struct State {
        var retained = Set<ColumnAddress>()
        var bounds: [ColumnAddress:Bounds] = [:]
        var stopped = false
    }
    private let state = Mutex(State())

    package init() {}

    package func retain(_ addresses: Set<ColumnAddress>) {
        state.withLock {
            guard !$0.stopped else { return }
            $0.retained = addresses
            $0.bounds = $0.bounds.filter { addresses.contains($0.key) }
        }
    }

    package func invalidate(_ addresses: Set<ColumnAddress>) {
        state.withLock { for address in addresses { $0.bounds[address] = nil } }
    }

    package func stop() { state.withLock { $0.stopped = true; $0.bounds.removeAll(); $0.retained.removeAll() } }

    package func remember(_ packet: TerrainPacket) {
        var lower = SIMD3<Float>(repeating: .infinity),upper = SIMD3<Float>(repeating: -.infinity)
        for range in packet.entityRanges {
            for quad in packet.objects[range.quads] {
                let g = quad.geometry
                let minimum = min(min(g.p0,g.p1),min(g.p2,g.p3)),maximum = max(max(g.p0,g.p1),max(g.p2,g.p3))
                lower = min(lower,SIMD3(minimum.x,minimum.y,minimum.z))
                upper = max(upper,SIMD3(maximum.x,maximum.y,maximum.z))
            }
        }
        let offset = SIMD3(Double(packet.address.x*16),0,Double(packet.address.z*16))
        state.withLock {
            guard !$0.stopped,$0.retained.contains(packet.address) else { return }
            $0.bounds[packet.address] = lower.x.isFinite ? Bounds(lower: offset+SIMD3<Double>(lower),upper: offset+SIMD3<Double>(upper)) : nil
        }
    }

    package func columns(for ray: BlockRay,limit: Double) -> [ColumnAddress] {
        state.withLock {
            guard !$0.stopped else { return [] }
            return $0.bounds.compactMap { address,bounds in
                ray.distance(to: bounds.lower,bounds.upper).flatMap { $0 <= limit ? address : nil }
            }.sorted()
        }
    }
}
