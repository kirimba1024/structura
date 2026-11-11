import Editing
import PixelUI
import SwiftUI

struct ApplyModeToggle: View {
    @Bindable var editing: EditingSession
    var session: DocumentSession?
    var includesApply = true
    var acceptsAction: () -> Bool = { true }

    var body: some View {
        HStack(spacing: Appearance.grid) {
            mode
            if includesApply, !editing.brushModel.applyImmediately { apply }
        }.fixedSize()
    }

    var apply: some View {
        IconActionButton(
            EditorCommand.apply.symbol, hint: session.map { EditorCommand.apply.hint(in: $0) } ?? EditorCommand.apply.hint(in: editing),
            disabledReason: session.map { EditorCommand.apply.disabledReason(in: $0) } ?? EditorCommand.apply.disabledReason(in: editing)
        ) {
            guard acceptsAction() else { return }
            if let session { EditorCommand.apply.perform(in: session) } else { EditorCommand.apply.perform(in: editing) }
        }
    }

    private var mode: some View {
        IconActionButton(
            editing.brushModel.applyImmediately ? "bolt.fill" : "eye",
            hint: editing.brushModel.applyImmediately
                ? "Apply immediately\nOne mode for the editor. Completed actions are accepted in memory. Click for Preview. Save writes the file."
                : "Preview\nOne mode for the editor. Supported actions prepare a preview; Apply accepts it and Cancel discards it. Other actions apply immediately. Save writes accepted changes to the file.",
            selected: true,
            disabledReason: session?.applyModeDisabledReason ?? (editing.canChangeApplyMode ? nil : "Finish the current gesture or operation first")
        ) {
            guard acceptsAction() else { return }
            if let session {
                session.setApplyImmediately(!editing.brushModel.applyImmediately)
            } else {
                editing.setApplyImmediately(!editing.brushModel.applyImmediately)
            }
        }.accessibilityLabel(editing.brushModel.applyImmediately ? "Apply immediately" : "Preview").accessibilityValue(
            editing.brushModel.applyImmediately ? "Immediate" : "Preview")
    }
}

extension DocumentSession {
    var applyModeBlockingDocument: DocumentSession? {
        let sessions = [self] + application.documentSessions.filter { $0 !== self }
        return sessions.first { $0.editing?.preview != nil || $0.entityTransform.hasPlayerPreview }
            ?? sessions.first { $0.editing?.canChangeApplyMode == false }
    }

    var applyModeDisabledReason: String? {
        guard let owner = applyModeBlockingDocument else { return nil }
        let action =
            owner.editing?.preview != nil || owner.entityTransform.hasPlayerPreview
            ? "Apply or cancel the pending preview" : "Finish the current gesture or operation"
        return action + " in “" + owner.title + "” before changing the editor's apply mode."
    }

    func returnToApplyModeBlocker() {
        guard let owner = applyModeBlockingDocument, owner !== self else { return }
        releaseInput(preservingPreview: true)
        application.workshop.resume(owner, preservingWorkspace: true)
    }

    func setApplyImmediately(_ immediate: Bool) {
        guard applyModeDisabledReason == nil else { return }
        editing?.setApplyImmediately(immediate)
    }
}
