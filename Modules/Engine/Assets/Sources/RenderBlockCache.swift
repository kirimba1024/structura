import Foundation
import Synchronization
import WorldModel

package final class RenderBlockCache: Sendable {
    private let materials: MaterialLibrary
    private let entries = Mutex<[BlockState: RenderBlock]>([:])
    private let limit: Int
    private let leafBackFaces: Bool

    package init(materials: MaterialLibrary, limit: Int = 4096, leafBackFaces: Bool = false) {
        self.materials = materials
        self.limit = max(1, limit)
        self.leafBackFaces = leafBackFaces
    }

    package func block(_ state: BlockState) -> RenderBlock {
        if let value = entries.withLock({ $0[state] }) { return value }
        let value = RenderBlock(state: state, materials: materials, leafBackFaces: leafBackFaces)
        entries.withLock {
            if $0.count >= limit { $0.removeAll(keepingCapacity: true) }
            $0[state] = value
        }
        return value
    }
}
