import Document
import Voxel
import Meshing
import Minecraft
import WorldModel
import Foundation

package enum PatternExpansion {
    package static let objectLimit = 64
    package static let effectLimit = 16

    package static func placement(from source: PlacementPlan,along axis: BlockAxis,by distance: Int) throws -> PlacementPlan? {
        guard WorldLimits.horizontal.contains(distance) else { throw WorldError.invalid("Expand distance exceeds the world border") }
        let entities = source.creatures ? try WorldEntity.read(.list(type: 10,source.clipboard.entities ?? []),dataVersion: source.clipboard.dataVersion) : []
        guard !entities.contains(where: { ["minecraft:player","Player","player"].contains($0.id) }) else {
            throw WorldError.invalid("Players cannot be repeated")
        }
        var stride = source.clipboard.size[axis.index]
        if source.clipboard.isEntityOnly {
            let boxes = entities.compactMap(EntityBounds.box)
            if let low = boxes.map({ $0.0[axis.index] }).min(),let high = boxes.map({ $0.1[axis.index] }).max() {
                stride = max(1,Int(ceil(high-low)))
            }
        }
        let count = abs(distance)/stride
        guard count > 0 else { return nil }
        let effects = entities.filter { EntityEffect.supports($0.id) }.count
        guard count <= EditLimits.copies,entities.count <= objectLimit/count,effects <= effectLimit/count else {
            throw WorldError.invalid("Expand supports up to \(EditLimits.copies) copies, \(objectLimit) new objects and \(effectLimit) new effects per drag")
        }
        var step = SIMD3<Int>.zero
        step[axis.index] = distance < 0 ? -stride : stride
        var result = source
        result.source = nil
        result.origin = source.origin+step
        result.step = step
        result.repeatCount = count
        result.actionLabel = "Expand"
        _ = try EditProposal.placement(result).validatedEdits()
        return result
    }
}
