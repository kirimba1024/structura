import Formats
import Voxel
import WorldModel

package enum ObjectDataCopy {
    package static func build(
        original: BlockClipboard, request: SelectionRequest, text: String, baseline: String, state: BlockState? = nil,
        baselineState: BlockState? = nil, check: () throws -> Void = {}
    ) throws
        -> BlockClipboard
    {
        if request.entity != nil {
            let edit = try EntityNBTEdit(original: original, request: request, text: text, baseline: baseline, remove: false, check: check)
            guard case .entity(let plan) = edit.proposal else { throw WorldError.invalid("Keep one entity to copy. Finish or cancel the removal first.") }
            let entity = plan.after
            return try IndividualTemplate(
                kind: entity.id == "minecraft:item" ? .item : .entity, state: .air,
                text: SNBT.encode(entity.data), dataVersion: original.dataVersion, baseline: entity.data
            ).clipboard()
        }
        guard request.selection.volume == 1 else { throw WorldError.invalid("Finish the pending data edit before copying this region") }
        let edit = try BlockNBTEdit(
            original: original, point: request.selection.lower, text: text, baseline: baseline, remove: false,
            state: state, baselineState: baselineState, check: check)
        guard case .edit(let operation, _, _) = edit.proposal, let value = operation.clipboard else {
            throw WorldError.invalid("The block data copy is unavailable")
        }
        return value.withoutEntities
    }
}
