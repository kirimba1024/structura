import Formats
import Foundation
import Voxel
import WorldModel

package enum EditProposal: Sendable {
    case edit(RegionEdit, label: String? = nil, brush: Bool = false)
    case placement(PlacementPlan)
    case stamps(StampStrokePlan)
    case entity(EntityTransformPlan)
    case entityGroup(EntityGroupEdit)
    case growStructure(BlockSelection)
    case createColumns(BlockSelection)
    case quarantineRemoval(QuarantineEntry)

    package var placement: PlacementPlan? {
        if case .placement(let plan) = self { return plan }
        return nil
    }
    package var isPlacement: Bool { placement != nil }
    package var showsBlockBounds: Bool {
        switch self {
        case .entity, .entityGroup: return false
        case .quarantineRemoval(let entry): return entry.record.blockPosition != nil
        case .placement(let plan): return !plan.clipboard.isEntityOnly
        case .stamps(let plan): return plan.edits.contains { $0.changesBlocks && $0.clipboard?.isEntityOnly != true }
        case .edit(let edit, _, _): return edit.changesBlocks && edit.clipboard?.isEntityOnly != true
        default: return true
        }
    }
    package var displayedEntity: WorldEntity? {
        switch self {
        case .entity(let plan): return plan.after
        case .placement(let plan) where plan.clipboard.isEntityOnly && plan.clipboard.entities?.count == 1:
            return try? WorldEntity.read(
                .list(
                    type: 10,
                    EntityTree.translated(
                        plan.clipboard.entities ?? [], by: plan.origin.vector, dataVersion: plan.clipboard.dataVersion, scope: plan.clipboard.anchorScope)),
                dataVersion: plan.clipboard.dataVersion
            ).first
        case .edit(let edit, _, _) where !showsBlockBounds && !edit.removeEntities && edit.entityReplacement == nil:
            return try? WorldEntity.read(
                .list(
                    type: 10,
                    EntityTree.translated(
                        edit.clipboard?.entities ?? [], by: edit.selection.lower.vector, dataVersion: edit.clipboard?.dataVersion, scope: edit.entityScope)),
                dataVersion: edit.clipboard?.dataVersion
            ).first
        default: return nil
        }
    }
    package var selection: BlockSelection {
        switch self {
        case .edit(let edit, _, _): return edit.selection
        case .placement(let plan): return plan.selection
        case .stamps(let plan): return plan.selection
        case .entity(let plan): return plan.selection
        case .entityGroup(let plan): return plan.selection
        case .growStructure(let selection), .createColumns(let selection): return selection
        case .quarantineRemoval(let entry): return entry.selection
        }
    }
    package var extent: BlockSelection { placement?.extent ?? selection }
    package var structureGrowth: BlockSelection? {
        switch self {
        case .edit(let edit, _, _): return edit.expandsStructure ? edit.selection : nil
        case .placement(let plan): return plan.extent
        case .stamps(let plan): return plan.structureGrowth
        case .entity(let plan): return plan.selection
        case .entityGroup(let plan): return plan.after == nil ? nil : plan.selection
        case .growStructure(let bounds): return bounds
        case .createColumns, .quarantineRemoval: return nil
        }
    }
    package var erase: Bool {
        if case .edit(let edit, _, _) = self { return edit.clipboard == nil && edit.entityReplacement == nil && edit.state.isAir }
        return false
    }
    package var showsRemovals: Bool {
        switch self {
        case .placement, .stamps, .entity, .entityGroup: return false
        case .edit(let edit, _, _): return edit.previewsRemovals || edit.clipboard == nil && edit.entityReplacement == nil
        default: return true
        }
    }
    package var brush: Bool {
        if case .stamps = self { return true }
        if case .edit(_, _, let brush) = self { return brush }
        return false
    }
    package var label: String {
        switch self {
        case .edit(let edit, let label, _): return label ?? (edit.matching != nil ? "Replace" : edit.state.isAir ? "Erase" : "Fill")
        case .placement(let plan): return plan.label
        case .stamps: return "Paint structures"
        case .entity(let plan): return plan.label
        case .entityGroup(let plan): return plan.label
        case .growStructure: return "Grow structure to selection"
        case .createColumns: return "Create empty columns"
        case .quarantineRemoval: return "Remove quarantined record"
        }
    }

    package func validatedEdits() throws -> [RegionEdit] {
        let edits: [RegionEdit]
        switch self {
        case .edit(let edit, _, let brush):
            edits = [try edit.updatingConnections(edit.updatesConnections || (brush && edit.changesBlocks && edit.clipboard == nil))]
        case .placement(let plan):
            edits = try plan.edits().map { try $0.expandingStructure() }
        case .stamps(let plan): edits = plan.edits
        case .entity(let plan): edits = try plan.edits()
        case .entityGroup(let plan): edits = try plan.edits()
        case .growStructure(let selection):
            try selection.validateDocument()
            return []
        case .createColumns(let selection):
            try selection.validateEdit()
            return []
        case .quarantineRemoval: return []
        }
        _ = try EditLimits.validate(edits)
        return edits
    }
}
