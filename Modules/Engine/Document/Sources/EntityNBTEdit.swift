import Formats
import Foundation
import Voxel
import WorldModel

package final class EntityNBTEdit: Sendable {
    package let proposal: EditProposal

    package convenience init(original: BlockClipboard, request: SelectionRequest, text: String, baseline: String?, remove: Bool, check: () throws -> Void = {})
        throws
    {
        try self.init(
            entities: original.entities ?? [], dataVersion: original.dataVersion, size: original.size, scope: original.anchorScope,
            request: request, text: text, baseline: baseline, remove: remove, check: check)
    }

    package convenience init(
        original: CapturedEntities, request: SelectionRequest, text: String, baseline: String?, remove: Bool, check: () throws -> Void = {}
    ) throws {
        try self.init(
            entities: original.entities, dataVersion: original.dataVersion, size: request.selection.dimensions, scope: original.anchorScope,
            request: request, text: text, baseline: baseline, remove: remove, check: check)
    }

    private init(
        entities: [NBT], dataVersion: Int, size: SIMD3<Int>, scope: ObjectAnchors.Scope,
        request: SelectionRequest, text: String, baseline: String?, remove: Bool, check: () throws -> Void
    ) throws {
        let selection = request.selection
        let existing =
            request.entity == nil
            ? entities
            : try EntityTree.translated(entities, by: selection.lower.vector, dataVersion: dataVersion, scope: .entity)
        let previous = NBT.compound(["Entities": .list(type: 10, existing)])
        if let baseline {
            let expected = try SNBT.decode(baseline, check: check).preservingEmptyListTypes(from: previous)
            guard previous == expected else {
                throw WorldError.invalid("These entities changed after your draft. Keep the draft or explicitly Reload before editing again.")
            }
        }
        let root = remove ? NBT.compound(["Entities": .list(type: 10, [])]) : try SNBT.decode(text, check: check).preservingEmptyListTypes(from: previous)
        guard let list = root["Entities"] else { throw WorldError.invalid("Keep the Entities list in the root compound") }
        let nodes = try list.compounds("Creatures")
        try WorldEntity.validateRoots(nodes, dataVersion: dataVersion)
        try check()
        if let entity = request.entity {
            guard nodes.count <= 1 else { throw WorldError.invalid("Keep one selected entity; use Add to create another") }
            if let node = nodes.first, let after = try WorldEntity.read(.list(type: 10, [node]), dataVersion: dataVersion).first {
                let plan = EntityTransformPlan(before: entity, after: after, label: "Edit entity data")
                _ = try plan.edits()
                proposal = .entity(plan)
            } else {
                let edit = RegionEdit(
                    selection: request.dependencyBounds,
                    patchingEntities: EntityPatch(before: [entity.data], after: [], scoped: false, selected: true), in: entity.containerColumn)
                proposal = .edit(edit, label: "Remove entity")
            }
        } else {
            let localBounds = BlockSelection(.zero, .zero + (size &- SIMD3(repeating: 1)))
            guard try nodes.allSatisfy({ try localBounds.contains(EntityTree.block($0)) }) else {
                throw WorldError.invalid("Keep creature positions inside the selected box")
            }
            let roots = try EntityTree.translated(nodes, by: selection.lower.vector, dataVersion: dataVersion, scope: scope)
            guard
                try roots.allSatisfy({
                    let point = try EntityTree.block($0)
                    return request.shape.contains(point, in: selection, thickness: request.thickness) && request.cells?.contains(point) != false
                })
            else { throw WorldError.invalid("Keep creature positions inside the selected area") }
            let edit = RegionEdit(
                selection: selection, replacingEntities: RegionEntityReplacement(dataVersion: dataVersion, roots: roots),
                shape: request.shape, cells: request.cells, thickness: request.thickness)
            proposal = .edit(edit, label: remove ? "Remove entities" : "Edit entities")
        }
    }
}
