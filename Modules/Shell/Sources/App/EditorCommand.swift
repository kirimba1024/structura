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
        case .apply: return editing.canApplyPreview && !editing.brushModel.strokeActive && !editing.busy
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

    @MainActor func disabledReason(in editing: EditingSession?) -> String? {
        guard !enabled(in: editing) else { return nil }
        guard let editing else { return "Open a world or structure first" }
        if editing.retired { return "This document is no longer active" }
        if self == .save,let restriction = editing.saveRestriction { return restriction }
        if editing.busy { return "Wait for the current edit to finish" }
        switch self {
        case .undo,.redo:
            if editing.preview != nil || editing.playerPreview { return "Apply or cancel the preview before using history" }
            if editing.brushModel.strokeActive { return "Finish or cancel the brush stroke before using history" }
            if editing.placement.reading { return "Wait for the clipboard to finish loading" }
            return self == .undo ? "There is nothing to undo" : "There is nothing to redo"
        case .apply:
            if case .quarantineRemoval? = editing.preview { return editing.previewDetail }
            return editing.brushModel.strokeActive ? "Finish the brush stroke before applying" : "Prepare a preview first"
        case .cancel: return "There is no preview or operation to cancel"
        case .save: return editing.fileBusy ? "Wait for the current file operation to finish" : "Saving this source is unavailable; export a selection"
        case .delete:
            return editing.selection == nil ? "Select blocks first" : "Apply or cancel the current preview before deleting the selection"
        }
    }

    @MainActor func disabledReason(in session: DocumentSession) -> String? {
        guard !enabled(in: session) else { return nil }
        if session.closing { return "This document is closing" }
        if session.exit.busy { return "Finish the pending close or save decision first" }
        if self == .apply,session.entityTransform.hasPlayerPreview {
            if session.players.busy { return "Wait for the current player operation to finish" }
            if session.editing?.busy == true { return "Wait for the current edit to finish" }
        }
        return disabledReason(in: session.editing) ?? "Open a world or structure first"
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
