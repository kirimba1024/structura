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
                ? "Apply immediately\nAccept each completed action without a preview. Click to switch to Preview. Save writes changes to the document. An existing preview still needs Apply or Cancel."
                : "Preview\nReview each change, then use Apply to accept it. Click to apply subsequent actions immediately. Save writes changes to the document.",
            selected: editing.brushModel.applyImmediately,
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
    var applyModeDisabledReason: String? {
        let sessions = application.documentSessions
        if sessions.contains(where: { $0.editing?.preview != nil || $0.entityTransform.hasPlayerPreview }) {
            return "Apply or cancel the pending preview before changing the editor's apply mode."
        }
        if sessions.contains(where: { $0.editing?.canChangeApplyMode == false }) {
            return "Finish the current gesture or operation before changing the editor's apply mode."
        }
        return nil
    }

    func setApplyImmediately(_ immediate: Bool) {
        guard applyModeDisabledReason == nil else { return }
        editing?.setApplyImmediately(immediate)
    }
}
