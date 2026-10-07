import Foundation

enum EditProposal: Sendable {
    case edit(RegionEdit,label: String? = nil,brush: Bool = false)
    case placement(PlacementPlan)
    case entity(EntityTransformPlan)
    case growStructure(BlockSelection)
    case createColumns(BlockSelection)
    case recovery(RecoveryPlan,file: URL)

    var placement: PlacementPlan? {
        if case .placement(let plan) = self { return plan }
        return nil
    }
    var isPlacement: Bool { placement != nil }
    var selection: BlockSelection {
        switch self {
        case .edit(let edit,_,_): return edit.selection
        case .placement(let plan): return plan.selection
        case .entity(let plan): return plan.selection
        case .growStructure(let selection),.createColumns(let selection): return selection
        case .recovery(let plan,_): return plan.selection
        }
    }
    var extent: BlockSelection { placement?.extent ?? selection }
    var erase: Bool {
        if case .edit(let edit,_,_) = self { return edit.clipboard == nil && edit.state.isAir }
        return false
    }
    var brush: Bool {
        if case .edit(_,_,let brush) = self { return brush }
        return false
    }
    var recoveryGrowth: RecoveryGrowth? {
        if case .recovery(let plan,_) = self { return plan.growth }
        return nil
    }
    var label: String {
        switch self {
        case .edit(let edit,let label,_): return label ?? (edit.matching != nil ? "Replace" : edit.state.isAir ? "Erase" : "Fill")
        case .placement(let plan): return plan.label
        case .entity(let plan): return plan.label
        case .growStructure: return "Grow structure to selection"
        case .createColumns: return "Create empty columns"
        case .recovery: return "Recover preserved edits"
        }
    }

    func validatedEdits() throws -> [RegionEdit] {
        let edits: [RegionEdit]
        switch self {
        case .edit(let edit,_,_): edits = [edit]
        case .placement(let plan): edits = try plan.edits()
        case .entity(let plan): edits = try plan.edits()
        case .recovery(let plan,_): edits = plan.edits
        case .growStructure(let selection):
            try selection.validateDocument()
            return []
        case .createColumns(let selection):
            try selection.validateEdit()
            return []
        }
        _ = try EditLimits.validate(edits)
        return edits
    }
}
