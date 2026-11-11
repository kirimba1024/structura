import Meshing

package struct BrushStrokeSamples {
    package static let capacity = 16_384
    package static let batchSize = 64
    private var rays: [BlockRay] = []
    private var consumed = 0
    package var count: Int { rays.count - consumed }
    package var storageBytes: Int { rays.capacity * MemoryLayout<BlockRay>.stride }
    package init() {}

    package mutating func append(_ ray: BlockRay) -> Bool {
        guard count < Self.capacity else { return false }
        if consumed >= Self.batchSize * 4, consumed * 2 >= rays.count {
            rays.removeFirst(consumed)
            consumed = 0
        }
        rays.append(ray)
        return true
    }

    package mutating func take() -> [BlockRay]? {
        guard count > 0 else { return nil }
        let end = min(rays.count, consumed + Self.batchSize)
        let batch = Array(rays[consumed..<end])
        consumed = end
        if consumed == rays.count {
            rays.removeAll(keepingCapacity: true)
            consumed = 0
        }
        return batch
    }
}
