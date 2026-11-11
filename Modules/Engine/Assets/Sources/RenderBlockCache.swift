import Foundation
import Synchronization
import WorldModel

package final class RenderBlockCache: Sendable {
    private let materials: MaterialLibrary
    private let entries = Mutex<[BlockState: RenderBlock]>([:])
    private let limit: Int

    package init(materials: MaterialLibrary, limit: Int = 4096) {
        self.materials = materials
        self.limit = max(1, limit)
    }

    package func block(_ state: BlockState) -> RenderBlock {
        if let value = entries.withLock({ $0[state] }) { return value }
        let value = RenderBlock(state: state, materials: materials)
        entries.withLock {
            if $0.count >= limit { $0.removeAll(keepingCapacity: true) }
            $0[state] = value
        }
        return value
    }
}
