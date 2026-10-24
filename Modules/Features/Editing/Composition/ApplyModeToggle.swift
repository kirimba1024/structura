import Editing
import PixelUI
import SwiftUI

struct ApplyModeToggle: View {
    @Bindable var editing: EditingSession
    var body: some View {
        Button { editing.setApplyImmediately(!editing.brushModel.applyImmediately) } label: {
            Image(systemName: editing.brushModel.applyImmediately ? "bolt.fill" : "bolt.slash")
                .frame(maxWidth: .infinity)
        }.buttonStyle(PixelButtonStyle(expands: true,selected: editing.brushModel.applyImmediately)).frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
            .disabled(!editing.canChangeApplyMode)
            .hoverHint(editing.brushModel.applyImmediately ? "Apply immediately · On\nFinish a stroke, move or rotation to apply and save it. Click to review a preview before applying. Undo is available. Virtual structures keep their own buffer until their first Save." : "Apply immediately · Off\nInspect the preview, then Apply to accept and save it. Click to apply and save when each gesture finishes. Undo is available. Virtual structures keep their own buffer until their first Save.")
            .accessibilityLabel("Apply immediately").accessibilityValue(editing.brushModel.applyImmediately ? "On" : "Off")
    }
}
