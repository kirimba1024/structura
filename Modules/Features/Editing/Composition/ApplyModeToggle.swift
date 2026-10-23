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
            .hoverHint(editing.brushModel.applyImmediately ? "Apply immediately · On\nBrush strokes, moves and rotations are accepted when you finish the gesture. Click to require a preview and Apply first. Each edit can be undone; Save writes the file." : "Apply immediately · Off\nEdits wait for Apply so you can inspect the preview. Click to accept edits as soon as the gesture finishes. Each edit can be undone; Save writes the file.")
            .accessibilityLabel("Apply immediately").accessibilityValue(editing.brushModel.applyImmediately ? "On" : "Off")
    }
}
