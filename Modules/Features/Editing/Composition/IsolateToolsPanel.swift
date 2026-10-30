import Editing
import PixelUI
import SwiftUI
import Voxel

struct IsolateToolsPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    var showsPlayback = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            if showsPlayback,editing.selectedEntity != nil {
                ModelPlaybackControls(session: session,editing: editing,idleAvailable: editing.isolatedTerrain?.hasAnimatedEntities == true,reduceMotion: reduceMotion)
            }
        }.disabled(!session.canChangeEditorMode)
    }
}
