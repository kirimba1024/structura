import Editing
import PixelUI
import SwiftUI

struct ApplyModeToggle: View {
    @Bindable var editing: EditingSession
    var session: DocumentSession?
    var includesApply = true

    var body: some View {
        HStack(spacing: Appearance.grid) {
            mode
            if includesApply, !editing.brushModel.applyImmediately || editing.preview != nil || editing.playerPreview { apply }
        }.fixedSize()
    }

    var apply: some View {
        IconActionButton(EditorCommand.apply.symbol,hint: session.map { EditorCommand.apply.hint(in: $0) } ?? EditorCommand.apply.hint(in: editing),
            disabledReason: session.map { EditorCommand.apply.disabledReason(in: $0) } ?? EditorCommand.apply.disabledReason(in: editing)) {
            if let session { EditorCommand.apply.perform(in: session) }
            else { EditorCommand.apply.perform(in: editing) }
        }
    }

    private var mode: some View {
        IconActionButton(editing.brushModel.applyImmediately ? "bolt.fill" : "bolt.slash",
            hint: editing.brushModel.applyImmediately ? "Apply immediately · On\nAccept each completed gesture without a preview. Save writes changes to the document. An existing preview still needs Apply or Cancel." : "Apply immediately · Off\nReview the preview, then use Apply to accept it. Save writes changes to the document.",
            selected: editing.brushModel.applyImmediately,disabledReason: editing.canChangeApplyMode ? nil : "Finish the current gesture or operation first") {
                editing.setApplyImmediately(!editing.brushModel.applyImmediately)
            }.accessibilityLabel("Apply immediately").accessibilityValue(editing.brushModel.applyImmediately ? "On" : "Off")
    }
}
