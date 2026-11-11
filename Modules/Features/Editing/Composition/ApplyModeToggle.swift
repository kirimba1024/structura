import Editing
import PixelUI
import SwiftUI

struct ApplyModeToggle: View {
    static let width: CGFloat = 112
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
        TextActionButton(
            "Apply", detail: "Accept the current preview. Save writes accepted changes to the file.",
            disabledReason: session.map { EditorCommand.apply.disabledReason(in: $0) } ?? EditorCommand.apply.disabledReason(in: editing)
        ) {
            guard acceptsAction() else { return }
            if let session { EditorCommand.apply.perform(in: session) } else { EditorCommand.apply.perform(in: editing) }
        }
    }

    private var mode: some View {
        PixelPicker(
            title: "Apply mode",
            selection: Binding(
                get: { editing.brushModel.applyImmediately },
                set: { value in
                    guard acceptsAction() else { return }
                    if let session { session.setApplyImmediately(value) } else { editing.setApplyImmediately(value) }
                }), values: [false, true], label: { $0 ? "Immediate" : "Preview" }, expands: true
        ).frame(width: Self.width)
            .hoverHint(
                editing.brushModel.applyImmediately
                    ? "Apply immediately\nCompleted actions are accepted immediately. Choose Preview to review edits before Apply. Save writes the file."
                    : "Preview\nSupported actions prepare a preview; Apply accepts it and Cancel discards it. Other actions apply immediately. Save writes accepted changes to the file."
            )
            .disabled(reason: session?.applyModeDisabledReason ?? (editing.canChangeApplyMode ? nil : "Finish the current gesture or operation first"))
            .accessibilityLabel("Apply mode").accessibilityValue(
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
