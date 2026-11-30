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

    package convenience init(original: CapturedEntities, request: SelectionRequest, roots: [NBT], check: () throws -> Void = {}) throws {
        try self.init(
            entities: original.entities, dataVersion: original.dataVersion, size: request.selection.dimensions, scope: original.anchorScope,
            request: request, text: "", baseline: nil, remove: false, replacement: .compound(["Entities": .list(type: 10, roots)]), check: check)
    }

    private init(
        entities: [NBT], dataVersion: Int, size: SIMD3<Int>, scope: ObjectAnchors.Scope,
        request: SelectionRequest, text: String, baseline: String?, remove: Bool, replacement: NBT? = nil, check: () throws -> Void
    ) throws {
        let selection = request.selection
        let existing =
            !request.isEntityTarget
            ? entities
            : try EntityTree.translated(entities, by: selection.lower.vector, dataVersion: dataVersion, scope: .entity)
        let previous = NBT.compound(["Entities": .list(type: 10, existing)])
        if let baseline {
            let expected = try SNBT.decode(baseline, check: check).preservingEmptyListTypes(from: previous)
            guard previous == expected else {
                throw WorldError.invalid("These entities changed. Cancel this operation and inspect the current entities before editing again.")
            }
        }
        let root =
            remove
            ? NBT.compound(["Entities": .list(type: 10, [])]) : try (replacement ?? SNBT.decode(text, check: check)).preservingEmptyListTypes(from: previous)
        guard let list = root["Entities"] else { throw WorldError.invalid("Keep the Entities list in the root compound") }
        let nodes = try list.compounds("Creatures")
        let validated = try WorldEntity.validateRoots(nodes, dataVersion: dataVersion)
        try check()
        if let group = request.group {
            let original = try WorldEntity.validateRoots(existing, dataVersion: dataVersion)
            guard existing.count == group.entities.count else { throw WorldError.invalid("The selected entity group changed") }
            let before = try EntitySelection(
                zip(existing, group.entities).map { root, owner in
                    guard let identity = EntityIdentity(root), identity == EntityIdentity(owner.data),
                        let value = original.first(where: { EntityIdentity($0.data) == identity })
                    else { throw WorldError.invalid("A selected entity changed; select it again") }
                    return WorldEntity(
                        id: value.id, position: value.position, yaw: value.yaw, data: value.data, containerColumn: owner.containerColumn,
                        vehicle: owner.vehicle,
                        version: value.version
                    )
                })
            if remove {
                proposal = .entityGroup(EntityGroupEdit(before: before, after: nil))
            } else {
                let expected = before.entities.compactMap { EntityIdentity($0.data) }
                let byID = EntityIdentity.indexed(nodes)
                guard nodes.count == before.entities.count, let byID, Set(byID.keys) == Set(expected) else {
                    throw WorldError.invalid("Keep the selected entities and their UUIDs. Select a different group in the scene to change the scope.")
                }
                let after = try before.entities.map { owner -> WorldEntity in
                    guard let identity = EntityIdentity(owner.data), let value = validated.first(where: { EntityIdentity($0.data) == identity }) else {
                        throw WorldError.invalid("A selected entity is unavailable")
                    }
                    return WorldEntity(
                        id: value.id, position: value.position, yaw: value.yaw, data: value.data, containerColumn: owner.containerColumn,
                        vehicle: owner.vehicle,
                        version: value.version
                    )
                }
                proposal = .entityGroup(EntityGroupEdit(before: before, editingData: try EntitySelection(after)))
            }
        } else if let entity = request.entity {
            guard nodes.count <= 1 else { throw WorldError.invalid("Keep one selected entity; use Add to create another") }
            if let after = validated.first {
                let plan = EntityTransformPlan(before: entity.withVersion(.known(dataVersion)), after: after, label: "Edit entity data")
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
