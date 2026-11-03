import DataEditing
import Document
import Editing
import Foundation

enum EditorSaveOwner: Equatable {
    case document
    case player(String?)
    case jigsaw(UUID)
}

extension DocumentSession {
    var playerSaveContext: DataEditorContext? {
        if let context = activeDataContext, context.target == .player { return context }
        return nil
    }

    var saveOwner: EditorSaveOwner {
        if !isIsolatedWorkspace, workshop.isJigsawRoom, !editsJigsawPart { return .jigsaw(application.jigsaw.identifier) }
        if let context = playerSaveContext { return playerOrDocumentSaveOwner(context.playerID) }
        if showsScene, selectedPointerTool == .select, let player = scenePlayer.selected { return playerOrDocumentSaveOwner(player.id) }
        if !isIsolatedWorkspace, editsJigsawPart || application.jigsaw.shown && application.jigsaw.project != nil {
            return .jigsaw(application.jigsaw.identifier)
        }
        return .document
    }

    private func playerOrDocumentSaveOwner(_ playerID: String?) -> EditorSaveOwner {
        guard let playerID, !players.hasUnsavedChanges(for: playerID), !entityTransform.hasPlayerPreview,
            editing?.hasUnsavedChanges == true || editing?.canQueueSave == true
        else { return .player(playerID) }
        return editsJigsawPart ? .jigsaw(application.jigsaw.identifier) : .document
    }
}

enum EditorCommand: CaseIterable, Hashable {
    case undo, redo, apply, cancel, save, delete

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
    var symbol: String {
        switch self {
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .apply: "checkmark"
        case .cancel: "xmark"
        case .save: "structura.save"
        case .delete: "trash"
        }
    }

    var hint: String {
        switch self {
        case .undo: "Undo · ⌘Z\nReverse the last accepted edit in this document. A completed gesture is one history step."
        case .redo: "Redo · ⇧⌘Z\nRestore the last edit you undid. Creating a new edit starts a new history branch."
        case .apply: "Apply · Return\nAccept this preview as one undoable edit. Save writes accepted changes to the document."
        case .cancel: "Cancel preview · Esc\nDiscard the current preview, placement or brush stroke. Previously accepted edits stay in the document."
        case .save: "Save · ⌘S\nWrite accepted edits to this document's source file. A preview must be applied first."
        case .delete:
            "Delete selection\nRemove the selected blocks and entities inside, or only the selected entity. Preview waits for Apply; Immediate applies now. Undo restores the contents."
        }
    }

    @MainActor static func primary(in editing: EditingSession) -> Self {
        if editing.blockTransform.active { return .undo }
        return editing.preview != nil || editing.playerPreview || editing.isStamping || editing.brushModel.strokeActive || editing.busy ? .cancel : .undo
    }

    @MainActor func title(in editing: EditingSession?) -> String {
        guard let editing else { return title }
        if editing.blockTransform.active, self == .undo || self == .redo { return title + " preview step" }
        if self == .save { return editing.structure == nil ? "Save world" : "Save structure" }
        if let entry = historyEntry(in: editing) { return title + " " + entry.label }
        return title
    }

    @MainActor func title(in session: DocumentSession) -> String {
        if self == .save {
            switch session.saveOwner {
            case .player: return "Save player"
            case .jigsaw: return "Save jigsaw project"
            case .document: return title(in: session.editing)
            }
        }
        if session.workshop.isJigsawRoom, !session.editsJigsawPart {
            if self == .undo || self == .redo { return title + " project change" }
        }
        if self == .apply, let context = session.activeDataContext, context.target != .player, session.editing?.preview == nil { return "Apply" }
        return title(in: session.editing)
    }

    @MainActor private func historyEntry(in editing: EditingSession) -> HistoryEntry? {
        guard self == .undo || self == .redo else { return nil }
        let history = editing.statusModel.history
        let index = history.cursor + (self == .redo ? 1 : 0)
        return history.entries.first { $0.index == index }
    }

    @MainActor func hint(in editing: EditingSession?) -> String {
        if let editing, editing.blockTransform.active, self == .undo || self == .redo {
            return title(in: editing) + "\nStep through this preview's transforms. Apply accepts the result as one document edit; Esc cancels the preview."
        }
        if let editing, let entry = historyEntry(in: editing) {
            let count = HistoryEntry.countDescription([entry]).map { " · " + $0 } ?? ""
            let detail = hint.split(separator: "\n", maxSplits: 1).last.map(String.init) ?? hint
            return title(in: editing) + count + (self == .undo ? " · ⌘Z" : " · ⇧⌘Z") + "\n" + detail
        }
        if self == .save, let editing {
            return title(in: editing) + " · ⌘S\nSave accepted edits to this document. Apply pending object input first."
        }
        return hint
    }

    @MainActor func hint(in session: DocumentSession) -> String {
        if session.workshop.isJigsawRoom, !session.editsJigsawPart, self == .undo || self == .redo {
            return title(in: session) + "\nRestore project settings. Source document history stays unchanged."
        }
        if self == .save {
            switch session.saveOwner {
            case .player: return "Save player · ⌘S\nValidate and save this player's fields, inventory and position."
            case .jigsaw: return "Save jigsaw project · ⌘S\nSave the current part, pools and generation settings to this project's file."
            case .document: return hint(in: session.editing)
            }
        }
        if self == .apply, let context = session.activeDataContext, context.target != .player, session.editing?.preview == nil {
            return "Apply\nAccept this data change as one undoable edit. Save writes accepted changes to the document."
        }
        if self == .apply, session.entityTransform.hasPlayerPreview {
            return "Apply player preview · Return\nAccept the displayed position and rotation in the player draft. Save player writes the profile."
        }
        return hint(in: session.editing)
    }

    @MainActor static func primary(in session: DocumentSession) -> Self {
        if session.workshop.isJigsawRoom, !session.editsJigsawPart { return .undo }
        return session.entityTransform.hasPlayerPreview ? .cancel : session.editing.map { primary(in: $0) } ?? .undo
    }

    @MainActor func enabled(in editing: EditingSession?) -> Bool { disabledReason(in: editing) == nil }
    @MainActor func enabled(in session: DocumentSession) -> Bool { disabledReason(in: session) == nil }

    @MainActor func disabledReason(in editing: EditingSession?) -> String? {
        guard let editing else { return "Open a world or structure first" }
        if editing.retired { return "This document is no longer active" }
        let temporary = editing.preview != nil || editing.playerPreview || editing.isStamping || editing.brushModel.strokeActive
        if self == .cancel, (temporary || editing.busy) && editing.canCancel { return nil }
        if self == .save {
            if let restriction = editing.saveRestriction { return restriction }
            if editing.fileBusy { return "Wait for the current file operation to finish" }
            if editing.objectModel.drafts.isDirty { return "Apply or discard object drafts before saving the document" }
            if !editing.statusModel.isDirty && !editing.isNewStructure && !editing.busy {
                return "All changes are saved"
            }
            if editing.canQueueSave { return nil }
        }
        if editing.busy { return "Wait for the current edit to finish" }
        switch self {
        case .undo, .redo:
            if self == .undo ? editing.blockTransform.canUndo : editing.blockTransform.canRedo { return nil }
            if editing.blockTransform.active { return self == .undo ? "There is no earlier preview step" : "There is no later preview step" }
            if editing.canNavigateHistory && (self == .undo ? editing.statusModel.canUndo : editing.statusModel.canRedo) { return nil }
            if editing.preview != nil || editing.playerPreview { return "Apply or cancel the preview before using history" }
            if editing.brushModel.strokeActive { return "Finish or cancel the brush stroke before using history" }
            if editing.placement.reading { return "Wait for the clipboard to finish loading" }
            return self == .undo ? "There is nothing to undo" : "There is nothing to redo"
        case .apply:
            if editing.canApplyPreview && !editing.brushModel.strokeActive { return nil }
            if let reason = editing.previewFailure { return reason }
            if case .quarantineRemoval? = editing.preview { return editing.previewDetail }
            return editing.brushModel.strokeActive ? "Finish the brush stroke before applying" : "Prepare a preview first"
        case .cancel: return "There is no preview or operation to cancel"
        case .save:
            return editing.canSaveToSource ? nil : "Saving this source is unavailable; export a selection"
        case .delete:
            if editing.selection != nil && !temporary { return nil }
            return editing.selection == nil ? "Select blocks first" : "Apply or cancel the current preview before deleting the selection"
        }
    }

    @MainActor func disabledReason(in session: DocumentSession, saving owner: EditorSaveOwner? = nil) -> String? {
        if let restriction = session.workshop.documentCommandRestriction { return restriction }
        if self == .save || self == .apply, session.dataAcceptanceID != nil { return "Wait for the current data operation to finish" }
        if session.closing { return "This document is closing" }
        if session.openingStage != nil { return "Wait for the document to finish opening" }
        if session.exit.busy || session.sheet == .exit { return "Finish the pending close or save decision first" }
        if session.templateFieldsShown {
            if self == .apply { return "Validate this item copy, or close it before applying source changes" }
            if self == .cancel { return nil }
        }
        if self == .save { return saveDisabledReason(in: session, owner: owner ?? session.saveOwner) }
        if session.workshop.isJigsawRoom, !session.editsJigsawPart {
            let workspace = session.application.jigsaw
            if workspace.busy || session.application.jigsawCommandBusy { return "Wait for the jigsaw operation to finish" }
            if workspace.hasPendingInput { return "Apply or discard pending jigsaw fields first" }
            switch self {
            case .undo: return workspace.canUndo ? nil : "There is no project change to undo"
            case .redo: return workspace.canRedo ? nil : "There is no project change to redo"
            default: return "Open a jigsaw part to edit its contents"
            }
        }
        if self == .apply, let context = session.activeDataContext, context.target != .player, let editing = session.editing, editing.preview == nil {
            if editing.retired { return "This document is no longer active" }
            if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
            guard let draft = context.draft(in: editing), !draft.text.isEmpty else { return "This object has no stored NBT data to apply" }
            return draft.isDirty ? nil : "There are no object field changes to apply"
        }
        if self == .apply, session.entityTransform.hasPlayerPreview {
            if session.players.busy { return "Wait for the current player operation to finish" }
            guard let editing = session.editing else { return "Open a world or structure first" }
            if editing.retired { return "This document is no longer active" }
            return editing.busy ? "Wait for the current edit to finish" : nil
        }
        if self == .cancel, let context = session.activeDataContext, context.target != .player,
            let editing = session.editing, context.draft(in: editing)?.isDirty == true
        {
            return nil
        }
        if self == .delete, let tool = session.selectedPointerTool, tool != .select { return "Switch to Select to delete the selection" }
        return disabledReason(in: session.editing)
    }

    @MainActor private func saveDisabledReason(in session: DocumentSession, owner: EditorSaveOwner) -> String? {
        if case .player(let id) = owner {
            guard let editing = session.editing else { return "Open a world or structure first" }
            if editing.retired { return "This document is no longer active" }
            if editing.busy { return "Wait for the current edit to finish" }
            if session.players.busy { return "Wait for the current player operation to finish" }
            if editing.preview != nil { return "Apply or cancel the document preview before saving this player" }
            if session.playerSaveContext != nil {
                if id == nil { return "Choose a saved player first" }
                if session.players.chosen != id { return "Return to this player before saving its changes" }
                return session.players.saveRestriction(for: session.players.selected)
            }
            if let restriction = playerSaveRestriction(for: session.scenePlayer.selected) { return restriction }
            return session.entityTransform.hasPlayerPreview ? nil : session.players.saveRestriction(for: session.scenePlayer.selected)
        }
        if case .jigsaw = owner, session.workshop.isJigsawRoom, !session.editsJigsawPart {
            let workspace = session.application.jigsaw
            if workspace.busy || session.application.jigsawCommandBusy { return "Wait for the jigsaw operation to finish" }
            if workspace.hasPendingInput { return "Apply or discard pending jigsaw fields first" }
            return workspace.project == nil ? "Create or open a jigsaw project first" : !workspace.isDirty ? "All project changes are saved" : nil
        }
        if let context = session.activeDataContext {
            if session.editing?.preview != nil { return "Apply or cancel the preview before saving these changes" }
            if let editing = session.editing, context.draft(in: editing)?.isDirty == true {
                return "Apply or reload this object's fields before saving the document"
            }
        }
        if case .jigsaw = owner {
            if session.application.jigsaw.busy || session.application.jigsawCommandBusy { return "Wait for the jigsaw operation to finish" }
            if session.application.jigsaw.hasPendingInput { return "Apply or discard pending jigsaw fields before saving" }
            if session.editing?.busy == true || session.editing?.fileBusy == true { return "Wait for the part's current operation" }
            if session.editing?.preview != nil || session.editing?.objectModel.drafts.isDirty == true { return "Apply or cancel the part's pending changes" }
            return session.application.jigsaw.isDirty || session.editsJigsawPart && session.editing?.hasUnsavedChanges == true
                ? nil : "All project changes are saved"
        }
        return disabledReason(in: session.editing)
    }

    @MainActor func perform(in session: DocumentSession, saving requestedOwner: EditorSaveOwner? = nil) {
        let owner = requestedOwner ?? session.saveOwner
        guard disabledReason(in: session, saving: owner) == nil else { return }
        if self == .cancel, session.templateFieldsShown {
            session.templateFieldsShown = false
            session.individual.cancel()
            return
        }
        if self == .save {
            switch owner {
            case .player: session.saveCurrentPlayer()
            case .jigsaw: session.saveJigsawProject()
            case .document: perform(in: session.editing)
            }
            return
        }
        if session.workshop.isJigsawRoom, !session.editsJigsawPart {
            switch self {
            case .undo: session.application.jigsaw.undo()
            case .redo: session.application.jigsaw.redo()
            default: break
            }
            return
        }
        if self == .apply, let context = session.activeDataContext, context.target != .player, session.editing?.preview == nil {
            session.applyDataEditorChanges(context)
            return
        }
        if self == .cancel, let context = session.activeDataContext, context.target != .player {
            session.rejectDataEditorChanges(context)
            return
        }
        if self == .cancel, session.cancelGhost() { return }
        if self == .apply, session.entityTransform.hasPlayerPreview {
            Task { await session.entityTransform.applyPlayer(in: session) }
        } else {
            perform(in: session.editing)
        }
    }

    @MainActor func perform(in editing: EditingSession?) {
        guard let editing, enabled(in: editing) else { return }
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
