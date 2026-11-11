import Assets
import Concurrency
import Foundation
import Meshing
import WorldModel

package actor EntityShapeCache {
    package init() {}
    private struct Entry {
        let entity: WorldEntity
        let bed: BlockState?
        let shape: EntityShape?
    }
    private let worker = WorkPool(name: "Entity picking", count: 1, priority: .interactive)
    private var materials: MaterialLibrary?
    private var blocks: (@Sendable (BlockPosition) async throws -> BlockState?)?
    private var entries: [Entry] = []
    private var epoch: UInt64 = 0

    package func connect(_ materials: MaterialLibrary?, blocks: (@Sendable (BlockPosition) async throws -> BlockState?)? = nil) {
        epoch &+= 1
        self.materials = materials
        self.blocks = blocks
        entries.removeAll()
    }

    package func shape(_ entity: WorldEntity, forward: SIMD3<Float>? = nil) async throws -> EntityShape? {
        let epoch = epoch
        var bed: BlockState?
        if LivingRootPose.asleep(entity), let position = LivingRootPose.sleepingPosition(entity.data), let blocks { bed = try await blocks(position) }
        guard epoch == self.epoch else { throw CancellationError() }
        if let entry = entries.first(where: { $0.entity == entity && $0.bed == bed }) { return forward.map { entry.shape?.facing($0) } ?? entry.shape }
        guard let materials else { return nil }
        let shape = try await worker.run { [bed] in try EntityShape.build(entity, materials: materials, bed: bed) }
        guard epoch == self.epoch else { throw CancellationError() }
        entries.append(Entry(entity: entity, bed: bed, shape: shape))
        if entries.count > 32 { entries.removeFirst(entries.count - 32) }
        return forward.map { shape?.facing($0) } ?? shape
    }
}
