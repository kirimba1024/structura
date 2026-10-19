import WorldModel
import Foundation

package struct BlockPattern: Sendable {
    package struct Entry: Sendable { package let state: BlockState; package let weight: UInt64 
        package init(state: BlockState, weight: UInt64) {
            self.state = state
            self.weight = weight
        }}
    package let entries: [Entry]
    package let seed: UInt64
    package var gradient: BlockAxis? = nil
    package var overrides: [BlockPosition:BlockState]?

    package func state(at p: BlockPosition,in selection: BlockSelection) -> BlockState {
        if let state = overrides?[p] { return state }
        if entries.count == 1 { return entries[0].state }
        let total = entries.reduce(UInt64(0)) { $0+$1.weight }
        var value: UInt64
        if let axis = gradient {
            let offset = SIMD3(p.x-selection.lower.x,p.y-selection.lower.y,p.z-selection.lower.z)[axis.index]
            value = min(total-1,UInt64(offset)*total/UInt64(selection.dimensions[axis.index]))
        } else {
            var hash = seed ^ (UInt64(bitPattern: Int64(p.x)) &* 0x9e3779b185ebca87)
            hash ^= UInt64(bitPattern: Int64(p.y)) &* 0xc2b2ae3d27d4eb4f
            hash ^= UInt64(bitPattern: Int64(p.z)) &* 0x165667b19e3779f9
            hash = (hash ^ (hash >> 30)) &* 0xbf58476d1ce4e5b9
            hash = (hash ^ (hash >> 27)) &* 0x94d049bb133111eb
            value = (hash ^ (hash >> 31)) % total
        }
        for entry in entries { if value < entry.weight { return entry.state }; value -= entry.weight }
        return entries.last!.state
    }
    package init(entries: [Entry], seed: UInt64, gradient: BlockAxis? = nil) {
        self.entries = entries
        self.seed = seed
        self.gradient = gradient
    }
}
