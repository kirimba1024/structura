import Voxel
import Formats
import WorldModel
import Foundation

package final class EntityNBTEdit: Sendable {
    package let proposal: EditProposal

    package init(original: BlockClipboard,request: SelectionRequest,text: String,baseline: String?,remove: Bool,check: () throws -> Void = {}) throws {
        let selection = request.selection
        let existing = request.entity == nil ? original.entities ?? [] : try EntityTree.translated(original.entities ?? [],by: selection.lower.vector,dataVersion: original.dataVersion,scope: .entity)
        let previous = NBT.compound(["Entities":.list(type: 10,existing)])
        if let baseline {
            let expected = try SNBT.decode(baseline,check: check).preservingEmptyListTypes(from: previous)
            guard previous == expected else { throw WorldError.invalid("These entities changed after your draft. Keep the draft or explicitly Reload before editing again.") }
        }
        let root = remove ? NBT.compound(["Entities":.list(type: 10,[])]) : try SNBT.decode(text,check: check).preservingEmptyListTypes(from: previous)
        guard let list = root["Entities"] else { throw WorldError.invalid("Keep the Entities list in the root compound") }
        let nodes = try list.compounds("Creatures")
        try WorldEntity.validateRoots(nodes,dataVersion: original.dataVersion)
        try check()
        if let entity = request.entity {
            guard nodes.count <= 1 else { throw WorldError.invalid("Keep one selected entity; use Add to create another") }
            if let node = nodes.first,let after = try WorldEntity.read(.list(type: 10,[node]),dataVersion: original.dataVersion).first {
                let plan = EntityTransformPlan(before: entity,after: after,label: "Edit entity data")
                _ = try plan.edits()
                proposal = .entity(plan)
            } else {
                let edit = RegionEdit(selection: selection,state: .air,changesBlocks: false,entityPatch: EntityPatch(before: [entity.data],after: [],scoped: false,selected: true))
                proposal = .edit(edit,label: "Remove entity")
            }
        } else {
            let localBounds = original.selection(at: .zero)
            guard try nodes.allSatisfy({ try localBounds.contains(EntityTree.block($0)) }) else {
                throw WorldError.invalid("Keep creature positions inside the selected box")
            }
            let result = BlockClipboard(dataVersion: original.dataVersion,size: original.size,palette: [.air],
                indices: [UInt32](repeating: BlockClipboard.omitted,count: original.indices.count),objects: [],entities: nodes)
            let edit = RegionEdit(selection: selection,state: .air,clipboard: result,removeEntities: true,preserveEntityIDs: true,changesBlocks: false)
            proposal = .edit(edit,label: remove ? "Remove entities" : "Edit entities")
        }
    }
}
