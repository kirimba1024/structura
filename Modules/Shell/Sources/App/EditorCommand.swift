import Editing
import Meshing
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
        editing.preview != nil || editing.playerPreview || editing.isStamping || editing.brushModel.strokeActive || editing.busy ? .cancel : .undo
    }

    @MainActor func enabled(in editing: EditingSession?) -> Bool {
        guard let editing else { return false }
        let temporary = editing.preview != nil || editing.playerPreview || editing.isStamping || editing.brushModel.strokeActive
        switch self {
        case .undo: return editing.canNavigateHistory && editing.statusModel.canUndo
        case .redo: return editing.canNavigateHistory && editing.statusModel.canRedo
        case .apply: return editing.preview != nil && !editing.brushModel.strokeActive && !editing.busy
        case .cancel: return (temporary || editing.busy) && editing.canCancel
        case .save: return !editing.busy && !editing.fileBusy && editing.canSaveToSource
        case .delete: return editing.selection != nil && !temporary && !editing.busy
        }
    }

    @MainActor func enabled(in session: DocumentSession) -> Bool {
        guard !session.closing,!session.exit.busy else { return false }
        if self == .apply,session.entityTransform.hasPlayerPreview { return !session.players.busy && session.editing?.busy == false }
        return enabled(in: session.editing)
    }

    @MainActor func perform(in session: DocumentSession) {
        guard enabled(in: session) else { return }
        if self == .cancel,session.cancelGhost() { return }
        if self == .apply,session.entityTransform.hasPlayerPreview {
            Task { await session.entityTransform.applyPlayer(in: session) }
        } else { perform(in: session.editing) }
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
