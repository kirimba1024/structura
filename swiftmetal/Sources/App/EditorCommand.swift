import Foundation

enum EditorCommand: CaseIterable, Hashable {
    case undo,redo,apply,cancel,save,delete

    var title: String {
        switch self {
        case .undo: "Undo"
        case .redo: "Redo"
        case .apply: "Apply"
        case .cancel: "Cancel"
        case .save: "Save"
        case .delete: "Delete selection"
        }
    }

    @MainActor static func primary(in editing: EditingSession) -> Self {
        editing.preview != nil || editing.isStamping || editing.brushModel.strokeActive || editing.busy ? .cancel : .undo
    }

    @MainActor func enabled(in editing: EditingSession?) -> Bool {
        guard let editing else { return false }
        let temporary = editing.preview != nil || editing.isStamping || editing.brushModel.strokeActive
        switch self {
        case .undo: return !temporary && !editing.busy && !editing.placement.reading && editing.statusModel.canUndo
        case .redo: return !temporary && !editing.busy && !editing.placement.reading && editing.statusModel.canRedo
        case .apply: return editing.preview != nil && !editing.brushModel.strokeActive && !editing.busy
        case .cancel: return (temporary || editing.busy) && editing.canCancel
        case .save: return !editing.busy && !editing.fileBusy
        case .delete: return editing.selection != nil && !temporary && !editing.busy
        }
    }

    @MainActor func perform(in editing: EditingSession?) {
        guard let editing,enabled(in: editing) else { return }
        switch self {
        case .undo: editing.undo()
        case .redo: editing.redo()
        case .apply: editing.apply()
        case .cancel: editing.cancel()
        case .save: editing.save()
        case .delete: editing.deleteSelection()
        }
    }
}
