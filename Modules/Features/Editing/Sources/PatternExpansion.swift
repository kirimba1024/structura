import Document
import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

package enum PatternExpansion {
    package static let objectLimit = 64
    package static let effectLimit = 16

    package static func placement(from source: PlacementPlan, along axis: BlockAxis, by distance: Int, check: @Sendable () throws -> Void = {}) throws
        -> PlacementPlan?
    {
        guard WorldLimits.horizontal.contains(distance) else { throw WorldError.invalid("Expand distance exceeds the world border") }
        guard distance != 0 else { return nil }
        let entities = source.creatures ? try WorldEntity.read(.list(type: 10, source.clipboard.entities ?? []), dataVersion: source.clipboard.dataVersion) : []
        guard !entities.contains(where: { ["minecraft:player", "Player", "player"].contains($0.id) }) else {
            throw WorldError.invalid("Players cannot be repeated")
        }
        var stride = source.clipboard.size[axis.index]
        if source.clipboard.isEntityOnly {
            let boxes = entities.compactMap(EntityBounds.box)
            if let low = boxes.map({ $0.0[axis.index] }).min(), let high = boxes.map({ $0.1[axis.index] }).max() {
                stride = max(1, Int((high - low).rounded()))
            }
        }
        let fullCount = abs(distance) / stride
        let remainder = source.clipboard.isEntityOnly ? 0 : abs(distance) % stride
        let count = fullCount + (remainder > 0 ? 1 : 0)
        guard count > 0 else { return nil }
        guard count <= EditLimits.gestureCopies else { throw WorldError.invalid("Expand supports up to \(EditLimits.gestureCopies) copies per drag") }
        let partial = remainder == 0 ? nil : try slice(source.clipboard, along: axis, count: remainder, negative: distance < 0, check: check)
        let partialEntities: [WorldEntity]
        if source.creatures, let partial {
            partialEntities = try WorldEntity.read(.list(type: 10, partial.entities ?? []), dataVersion: partial.dataVersion)
        } else {
            partialEntities = []
        }
        let effects = entities.filter { EntityEffect.supports($0.id) }.count * fullCount + partialEntities.filter { EntityEffect.supports($0.id) }.count
        guard entities.count * fullCount + partialEntities.count <= objectLimit, effects <= effectLimit else {
            throw WorldError.invalid(
                "Expand supports up to \(EditLimits.gestureCopies) copies, \(objectLimit) new objects and \(effectLimit) new effects per drag")
        }
        var step = SIMD3<Int>.zero
        step[axis.index] = distance < 0 ? -stride : stride
        var result = source
        result.sourceCapture = nil
        result.origin = source.origin + step
        result.step = step
        result.repeatCount = count
        var tailOffset = SIMD3<Int>.zero
        if distance < 0, remainder > 0 { tailOffset[axis.index] = stride - remainder }
        result.tail = partial.map { PlacementPlan.Tail(clipboard: $0, offset: tailOffset) }
        result.isExpansion = true
        result.actionLabel = nil
        _ = try EditProposal.placement(result).validatedEdits()
        return result
    }

    private static func slice(_ value: BlockClipboard, along axis: BlockAxis, count: Int, negative: Bool, check: @Sendable () throws -> Void) throws
        -> BlockClipboard
    {
        var size = value.size
        var offset = SIMD3<Int>.zero
        size[axis.index] = count
        if negative { offset[axis.index] = value.size[axis.index] - count }
        var indices: [UInt32] = []
        indices.reserveCapacity(size.x * size.y * size.z)
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x {
                    if indices.count & 4095 == 0 { try check() }
                    let p = SIMD3(x, y, z) &+ offset
                    indices.append(value.indices[p.x + p.z * value.size.x + p.y * value.size.x * value.size.z])
                }
            }
        }
        let lower = Double(offset[axis.index])
        let upper = lower + Double(count)
        let entities = try (value.entities ?? []).filter {
            let position = try EntityTree.position($0)
            return position[axis.index] >= lower && position[axis.index] < upper
        }
        let shift = BlockPosition(x: -offset.x, y: -offset.y, z: -offset.z)
        let objects = try value.objects.filter { $0.position[axis] >= offset[axis.index] && $0.position[axis] < offset[axis.index] + count }
            .map { try $0.translated(by: shift, dataVersion: value.dataVersion) }
        let moved = try EntityTree.translated(entities, by: -SIMD3<Double>(offset), dataVersion: value.dataVersion, scope: value.anchorScope)
        return BlockClipboard(
            dataVersion: value.dataVersion, size: size, palette: value.palette, indices: indices, objects: objects, entities: moved,
            entityScope: value.anchorScope)
    }
}
