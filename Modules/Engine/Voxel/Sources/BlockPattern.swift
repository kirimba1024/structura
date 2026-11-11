import Foundation
import WorldModel

package struct BlockPattern: Sendable {
    package struct Entry: Sendable {
        package let state: BlockState
        package let weight: UInt64
        package let retainsWater: Bool
        package let fixedConnections: Set<String>
        package init(state: BlockState, weight: UInt64, retainsWater: Bool = false, fixedConnections: Set<String> = []) {
            self.state = state
            self.weight = weight
            self.retainsWater = retainsWater
            self.fixedConnections = fixedConnections
        }
    }
    package let entries: [Entry]
    package let seed: UInt64
    package var gradient: BlockAxis? = nil
    package var overrides: [BlockPosition: Entry]?

    package func state(at p: BlockPosition, in selection: BlockSelection) -> BlockState {
        entry(at: p, in: selection).state
    }
    package func entry(at p: BlockPosition, in selection: BlockSelection) -> Entry {
        if let entry = overrides?[p] { return entry }
        if entries.count == 1 { return entries[0] }
        let total = entries.reduce(UInt64(0)) { $0 + $1.weight }
        var value: UInt64
        if let axis = gradient {
            let offset = SIMD3(p.x - selection.lower.x, p.y - selection.lower.y, p.z - selection.lower.z)[axis.index]
            value = min(total - 1, UInt64(offset) * total / UInt64(selection.dimensions[axis.index]))
        } else {
            var hash = seed ^ (UInt64(bitPattern: Int64(p.x)) &* 0x9e37_79b1_85eb_ca87)
            hash ^= UInt64(bitPattern: Int64(p.y)) &* 0xc2b2_ae3d_27d4_eb4f
            hash ^= UInt64(bitPattern: Int64(p.z)) &* 0x1656_67b1_9e37_79f9
            hash = (hash ^ (hash >> 30)) &* 0xbf58_476d_1ce4_e5b9
            hash = (hash ^ (hash >> 27)) &* 0x94d0_49bb_1331_11eb
            value = (hash ^ (hash >> 31)) % total
        }
        for entry in entries {
            if value < entry.weight { return entry }
            value -= entry.weight
        }
        return entries.last!
    }
    package init(entries: [Entry], seed: UInt64, gradient: BlockAxis? = nil) {
        self.entries = entries
        self.seed = seed
        self.gradient = gradient
    }
}
