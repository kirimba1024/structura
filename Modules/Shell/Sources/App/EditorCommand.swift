import Concurrency
import DataEditing
import Document
import Editing
import Foundation
import PixelUI

enum EditorSaveOwner: Equatable {
    case document
    case player(String?)
}

@MainActor struct EditorSaveFeedback {
    let unsaved: Bool
    let detail: String
    let progress: LoadingProgress?
    let notice: String?
    let result: String?

    init(editing: EditingSession?) {
        unsaved = editing?.hasUnsavedChanges == true
        progress = editing?.statusModel.saveProgress
        notice = editing?.saveNotice
        result = editing?.statusModel.savedMessage
        if editing?.objectModel.dataInput.isDirty == true {
            detail = "Apply or cancel the current data operation before saving the document."
        } else if editing?.isNewStructure == true {
            detail = unsaved ? "Unsaved structure changes. Save chooses its first file." : "New structure in memory. Save chooses its first file."
        } else if unsaved {
            detail = "Unsaved document changes, accepted in memory. Save writes them to the file."
        } else if editing != nil {
            detail = "No unsaved document changes. Apply accepts a preview in memory."
        } else {
            detail = "Open a world or structure first."
        }
    }

    init(session: DocumentSession) {
        switch session.saveOwner {
        case .document:
            self = EditorSaveFeedback(editing: session.editing)
        case .player(let id):
            unsaved = id.map { session.players.hasUnsavedChanges(for: $0) } ?? false
            progress = nil
            notice = nil
            result = nil
            if id == nil {
                detail = "Choose a saved player first."
            } else if session.entityTransform.hasPlayerPreview, session.scenePlayer.selected?.id == id {
                detail = "Player position preview. Save player accepts this position and writes the profile."
            } else if let id, session.players.hasUnacceptedInput(for: id) {
                detail = "Current player input awaits Apply or Save player. Save validates all tabs before writing."
            } else if unsaved {
                detail = "Unsaved player changes. Save player validates and writes this profile."
            } else {
                detail = "No unsaved player changes. Document edits are saved separately."
            }
        }
    }
}

extension DocumentSession {
    var playerSaveContext: DataEditorContext? {
        if let context = activeDataContext, context.target == .player { return context }
        return nil
    }

    var saveOwner: EditorSaveOwner {
        if let context = playerSaveContext { return .player(context.playerID) }
        if showsScene, selectedPointerTool == .select, let player = scenePlayer.selected { return .player(player.id) }
        return .document
    }

}

enum EditorCommand: CaseIterable, Hashable {
    case undo, redo, apply, cancel, save, delete

    private enum EditTarget {
        case template, playerPreview, scene
        case playerData(DataEditorContext)
        case objectData(DataEditorContext)
    }

    @MainActor private func editTarget(in session: DocumentSession) -> EditTarget? {
        guard self == .apply || self == .cancel else { return nil }
        if session.templateFieldsShown { return .template }
        if let context = session.playerSaveContext,
            self == .apply || context.playerID.map({ session.players.hasUnacceptedInput(for: $0) }) == true
        {
            return .playerData(context)
        }
        if let context = session.activeDataContext, context.target != .player, self == .cancel || session.editing?.preview == nil {
            return .objectData(context)
        }
        return session.entityTransform.hasPlayerPreview ? .playerPreview : .scene
    }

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
        case .undo: CommandIcon.undo.symbol
        case .redo: CommandIcon.redo.symbol
        case .apply: CommandIcon.apply.symbol
        case .cancel: CommandIcon.cancel.symbol
        case .save: CommandIcon.save.symbol
        case .delete: CommandIcon.delete.symbol
        }
    }

    var hint: String {
        switch self {
        case .undo: "Undo · ⌘Z\nReverse the last accepted data change in this document. Preview and tool settings do not create history steps."
        case .redo: "Redo · ⇧⌘Z\nRestore the last data change you undid. A new accepted edit starts a new history branch; navigation and settings keep Redo."
        case .apply: "Apply · Return\nAccept this preview as one undoable edit. Save writes accepted changes to the document."
        case .cancel: "Cancel preview · Esc\nDiscard the current preview, placement or brush stroke. Previously accepted edits stay in the document."
        case .save: "Save · ⌘S\nWrite accepted edits to this document's source file. A preview must be applied first."
        case .delete:
            "Delete selection\nRemove the selected blocks and entities inside, or only the selected entity. Preview waits for Apply; Immediate applies now. Undo restores the contents."
        }
    }

    @MainActor func title(in editing: EditingSession?) -> String {
        guard let editing else { return title }
        if self == .save { return editing.structure == nil ? "Save world" : "Save structure" }
        if let entry = historyEntry(in: editing) { return title + " " + entry.label }
        return title
    }

    @MainActor func title(in session: DocumentSession) -> String {
        if self == .apply, case .playerData? = editTarget(in: session) { return "Apply player changes" }
        if self == .save {
            switch session.saveOwner {
            case .player: return "Save player"
            case .document: return title(in: session.editing)
            }
        }
        return title(in: session.editing)
    }

    @MainActor private func historyEntry(in editing: EditingSession) -> HistoryEntry? {
        guard self == .undo || self == .redo else { return nil }
        let history = editing.statusModel.history
        let index = history.cursor + (self == .redo ? 1 : 0)
        return history.entries.first { $0.index == index && $0.compensation == nil }
    }

    @MainActor func hint(in editing: EditingSession?) -> String {
        if let editing, let entry = historyEntry(in: editing) {
            let count = HistoryEntry.countDescription([entry]).map { " · " + $0 } ?? ""
            let detail = hint.split(separator: "\n", maxSplits: 1).last.map(String.init) ?? hint
            return title(in: editing) + count + (self == .undo ? " · ⌘Z" : " · ⇧⌘Z") + "\n" + detail
        }
        if self == .save, let editing {
            return title(in: editing) + " · ⌘S\nSave accepted edits to this document. Apply pending object input first."
        }
        if self == .apply, let feedback = editing?.scenePreviewFeedback { return hint + "\n" + feedback }
        return hint
    }

    @MainActor func hint(in session: DocumentSession) -> String {
        let target = editTarget(in: session)
        if case .playerData? = target {
            if self == .apply {
                return
                    "Apply player changes\nAccept the current properties, fields and inventory together in memory. Undo reverses this action; Save player writes the profile."
            }
            if self == .cancel {
                return
                    "Cancel player input\nDiscard unaccepted player fields and restore the last accepted profile data. Previously accepted changes stay in memory."
            }
        }
        if self == .save {
            switch session.saveOwner {
            case .player: return "Save player · ⌘S\nValidate and save this player's fields, inventory and position."
            case .document: return hint(in: session.editing)
            }
        }
        if self == .apply, case .objectData? = target {
            return "Apply\nAccept this data change as one undoable edit. Save writes accepted changes to the document."
        }
        if self == .apply, case .playerPreview? = target {
            return "Apply player preview · Return\nAccept the displayed position and rotation in the current profile. Save player writes it."
        }
        return hint(in: session.editing)
    }

    @MainActor func enabled(in editing: EditingSession?) -> Bool { disabledReason(in: editing) == nil }
    @MainActor func enabled(in session: DocumentSession) -> Bool { disabledReason(in: session) == nil }

    @MainActor func disabledReason(in editing: EditingSession?) -> String? {
        guard let editing else { return "Open a world or structure first" }
        if editing.retired { return "This document is no longer active" }
        let temporary =
            editing.preview != nil || editing.preparingGroupMove || editing.playerPreview || editing.placement.drawingStructureStroke
            || editing.brushModel.strokeActive || editing.pendingBrushGestures > 0
        if self == .cancel, (temporary || editing.busy) && editing.canCancel { return nil }
        if self == .save {
            if editing.pendingBrushGestures > 0 { return "Finish or cancel the pending brush strokes before saving" }
            if let restriction = editing.saveRestriction { return restriction }
            if editing.fileBusy { return "Wait for the current file operation to finish" }
            if editing.objectModel.dataInput.isDirty { return "Apply or cancel the current data operation before saving the document" }
            if let restriction = editing.firstSavePreviewRestriction { return restriction }
            if !editing.hasUnsavedChanges && !editing.isNewStructure && !editing.busy {
                return "All changes are saved"
            }
            if editing.canQueueSave { return nil }
        }
        if editing.busy { return "Wait for the current edit to finish" }
        switch self {
        case .undo, .redo:
            if editing.historyReadiness?.isPending == true { return "Wait for the current input or player operation to finish" }
            if editing.blockTransform.isRunning { return "Wait for the transform preview to finish" }
            if editing.canNavigateHistory && (self == .undo ? editing.statusModel.canUndo : editing.statusModel.canRedo) { return nil }
            if editing.preview != nil || editing.preparingGroupMove || editing.playerPreview { return "Apply or cancel the preview before using history" }
            if editing.brushModel.strokeActive { return "Finish or cancel the brush stroke before using history" }
            if editing.placement.reading { return "Wait for the clipboard to finish loading" }
            return self == .undo ? "There is nothing to undo" : "There is nothing to redo"
        case .apply:
            if editing.replacingPresentedPreview { return "Updating preview. Wait for the current result before applying" }
            if editing.previewHasNoChanges, !editing.brushModel.strokeActive {
                return editing.previewDetail.isEmpty ? "No changes to apply" : editing.previewDetail
            }
            if editing.canApplyPreview && !editing.brushModel.strokeActive { return nil }
            if let reason = editing.previewFailure { return reason }
            if case .quarantineRemoval? = editing.preview { return editing.previewDetail }
            return editing.brushModel.strokeActive ? "Finish the brush stroke before applying" : "Prepare a preview first"
        case .cancel: return "There is no preview or operation to cancel"
        case .save:
            return editing.canSaveToSource ? nil : "Saving this source is unavailable; export a selection"
        case .delete:
            if (editing.selection != nil || editing.selectedGroup != nil) && !temporary { return nil }
            return editing.selection == nil && editing.selectedGroup == nil
                ? "Select blocks or entities first" : "Apply or cancel the current preview before deleting the selection"
        }
    }

    @MainActor func disabledReason(in session: DocumentSession, saving owner: EditorSaveOwner? = nil) -> String? {
        disabledReason(in: session, saving: owner ?? session.saveOwner, target: editTarget(in: session))
    }

    @MainActor private func disabledReason(in session: DocumentSession, saving owner: EditorSaveOwner, target: EditTarget?) -> String? {
        if session.application.resourcesChanging { return "Wait for textures and models to finish updating" }
        if session.commandContext == .jigsaw { return "Jigsaw is view only" }
        if let restriction = session.workshop.documentCommandRestriction { return restriction }
        if self == .save || self == .apply, session.dataWork.accepting { return "Wait for the current data operation to finish" }
        if session.closing { return "This document is closing" }
        if session.openingStage != nil { return "Wait for the document to finish opening" }
        if session.exit.busy || session.exit.confirmationShown { return "Finish the pending close or save decision first" }
        if self == .save { return saveDisabledReason(in: session, owner: owner) }
        switch target {
        case .template:
            return self == .apply ? "Validate this item copy, or close it before applying source changes" : nil
        case .playerData(let context):
            if self == .cancel { return nil }
            guard let id = context.playerID, session.players.chosen == id, let player = session.players.selected else { return "Choose a saved player first" }
            if session.players.busy { return "Wait for the current player operation to finish" }
            if let restriction = playerSaveRestriction(for: player) { return restriction }
            return session.players.hasUnacceptedInput(for: id) ? nil : "There are no player changes to apply"
        case .objectData(let context):
            guard !session.dataWork.accepting else { return "Wait for the current data operation to finish" }
            guard let editing = session.editing else { return "Open a world or structure first" }
            if editing.retired { return "This document is no longer active" }
            guard context.matches(in: editing) else { return "Reopen Properties for the current object" }
            if self == .cancel {
                if context.draft(in: editing)?.isDirty == true || context.offersBatchNBT && editing.objectModel.hasBatchNBTInput { return nil }
                return disabledReason(in: editing)
            }
            if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
            guard !context.bulkBlocks, let draft = context.draft(in: editing), !draft.text.isEmpty || draft.blockState != draft.baselineState else {
                return "This object has no stored data changes to apply"
            }
            return draft.isDirty ? nil : "There are no object field changes to apply"
        case .playerPreview where self == .apply:
            if session.players.busy { return "Wait for the current player operation to finish" }
            guard let editing = session.editing else { return "Open a world or structure first" }
            if editing.retired { return "This document is no longer active" }
            return editing.busy ? "Wait for the current edit to finish" : nil
        default: break
        }
        if self == .delete, session.toolWorkspace == .search || session.selectedPointerTool.map({ $0 != .select }) == true {
            return "Switch to Select to delete the selection"
        }
        return disabledReason(in: session.editing)
    }

    @MainActor private func saveDisabledReason(in session: DocumentSession, owner: EditorSaveOwner) -> String? {
        if case .player(let id) = owner {
            guard let editing = session.editing else { return "Open a world or structure first" }
            if editing.retired { return "This document is no longer active" }
            if editing.busy { return "Wait for the current edit to finish" }
            if session.players.busy { return "Wait for the current player operation to finish" }
            if session.playerSaveContext != nil {
                if id == nil { return "Choose a saved player first" }
                if session.players.chosen != id { return "Return to this player before saving its changes" }
                return session.players.saveRestriction(for: session.players.selected)
            }
            if let restriction = playerSaveRestriction(for: session.scenePlayer.selected) { return restriction }
            return session.entityTransform.hasPlayerPreview ? nil : session.players.saveRestriction(for: session.scenePlayer.selected)
        }
        if let context = session.activeDataContext {
            if session.editing?.preview != nil { return "Apply or cancel the preview before saving these changes" }
            if let editing = session.editing, context.draft(in: editing)?.isDirty == true {
                return "Apply or reload this object's fields before saving the document"
            }
        }
        return disabledReason(in: session.editing)
    }

    @MainActor func perform(in session: DocumentSession, saving requestedOwner: EditorSaveOwner? = nil) {
        let owner = requestedOwner ?? session.saveOwner
        let target = editTarget(in: session)
        guard disabledReason(in: session, saving: owner, target: target) == nil else { return }
        switch target {
        case .template:
            if session.individual.cancelNewIsolatePlacement() { return }
            session.templateFieldsShown = false
            session.individual.cancel()
        case .objectData(let context):
            if self == .apply { session.applyDataEditorChanges(context) } else { session.rejectDataEditorChanges(context) }
        case .playerData(let context):
            if self == .apply {
                session.applyPlayerDataChanges()
            } else {
                session.dataWork.cancel()
                session.playerData.cancel()
                session.players.cancelFieldInput()
                session.refreshPlayerDataPreview(context)
            }
        case .playerPreview:
            if self == .apply { Task { await session.entityTransform.applyPlayer(in: session) } } else { _ = session.cancelGhost() }
        case .scene:
            if self == .cancel, session.cancelGhost() { return }
            perform(in: session.editing)
        case nil:
            if self == .save, case .player = owner {
                session.saveCurrentPlayer()
                return
            }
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
