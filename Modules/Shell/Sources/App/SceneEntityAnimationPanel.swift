import Document
import Editing
import PixelUI
import SwiftUI

struct SceneEntityAnimationPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Animations").font(Appearance.body)
            Text("Watch the preview in the 3D view.").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            let controls = ModelPlaybackControls(
                session: session, editing: editing,
                animationReady: session.sceneAnimation.ready != nil, reduceMotion: reduceMotion, scene: true)
            if let entity = editing.selectedEntity {
                Text(ObjectNames.label(entity)).font(Appearance.body).lineLimit(2).hoverHint(entity.id)
            } else {
                Text("Select a creature to preview its clips.")
                    .font(Appearance.note).fixedSize(horizontal: false, vertical: true)
            }
            controls.disabled(!session.canChangeEditorMode)
            Text(controls.availabilityText)
                .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
            if !session.canChangeEditorMode {
                Text("Wait for the current operation before changing the preview.").font(Appearance.note).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).frame(width: Appearance.panelWidth)
            .foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}
