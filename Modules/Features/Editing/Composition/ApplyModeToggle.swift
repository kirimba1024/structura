import Editing
import PixelUI
import SwiftUI

struct ApplyModeToggle: View {
    @Bindable var editing: EditingSession
    var session: DocumentSession?

    var body: some View {
        HStack(spacing: Appearance.grid) {
            mode
            if !editing.brushModel.applyImmediately {
                IconActionButton(EditorCommand.apply.symbol,hint: session.map { EditorCommand.apply.hint(in: $0) } ?? EditorCommand.apply.hint(in: editing),
                    disabledReason: session.map { EditorCommand.apply.disabledReason(in: $0) } ?? EditorCommand.apply.disabledReason(in: editing)) {
                    if let session { EditorCommand.apply.perform(in: session) }
                    else { EditorCommand.apply.perform(in: editing) }
                }
            }
        }.fixedSize()
    }

    private var mode: some View {
        IconActionButton(editing.brushModel.applyImmediately ? "bolt.fill" : "bolt.slash",
            hint: editing.brushModel.applyImmediately ? "Apply immediately · On\nAccept and save each completed gesture. Turn off to review a preview first." : "Apply immediately · Off\nReview the ghost, then use the adjacent checkmark to accept and save it.",
            selected: editing.brushModel.applyImmediately,disabledReason: editing.canChangeApplyMode ? nil : "Finish the current gesture or operation first") {
                editing.setApplyImmediately(!editing.brushModel.applyImmediately)
            }.accessibilityLabel("Apply immediately").accessibilityValue(editing.brushModel.applyImmediately ? "On" : "Off")
    }
}
