import Voxel
import Meshing
import Assets
import Concurrency
import WorldModel
import Foundation

package actor EntityShapeCache {
    package init() {}
    private struct Entry { let entity: WorldEntity; let shape: EntityShape? }
    private let worker = WorkPool(name: "Entity picking",count: 1,priority: .interactive)
    private var materials: MaterialLibrary?
    private var entries: [Entry] = []
    private var epoch: UInt64 = 0

    package func connect(_ materials: MaterialLibrary?) { epoch &+= 1; self.materials = materials; entries.removeAll() }

    package func shape(_ entity: WorldEntity) async throws -> EntityShape? {
        if let entry = entries.first(where: { $0.entity == entity }) { return entry.shape }
        guard let materials else { return nil }
        let epoch = epoch
        let shape = try await worker.run { try EntityShape.build(entity,materials: materials) }
        guard epoch == self.epoch else { throw CancellationError() }
        entries.append(Entry(entity: entity,shape: shape))
        if entries.count > 32 { entries.removeFirst(entries.count-32) }
        return shape
    }
}
