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
            PixelActionGroup {
                ForEach(PointerTool.allCases,id: \.self) { tool in
                    IconActionButton(tool == .select ? "cursorarrow" : tool == .paint ? "paintbrush" : "eraser",
                        title: tool == .select ? "Select in isolation" : tool == .paint ? "Build in isolation" : "Erase in isolation",
                        detail: tool == .select ? "Select and move the isolated contents. Right-drag orbits around them." : tool == .paint ? "Place blocks beside the isolated contents in this document. Undo restores each completed stroke." : "Remove isolated blocks or objects. Undo restores each completed stroke.",
                        selected: session.selectedPointerTool == tool) { session.chooseIsolateTool(tool) }
                }
            }
            if showsPlayback,editing.selectedEntity != nil {
                ModelPlaybackControls(session: session,editing: editing,idleAvailable: editing.isolatedTerrain?.hasAnimatedEntities == true,reduceMotion: reduceMotion)
            }
        }.disabled(!session.canChangeEditorMode)
    }
}
