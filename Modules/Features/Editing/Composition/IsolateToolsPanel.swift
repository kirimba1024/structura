import Assets
import Editing
import PixelUI
import SwiftUI
import Voxel

struct IsolateToolsPanel: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                ForEach(PointerTool.allCases,id: \.self) { tool in
                    IconActionButton(tool == .select ? "cursorarrow" : tool == .paint ? "paintbrush" : "eraser",
                        title: tool == .select ? "Select in isolation" : tool == .paint ? "Build in isolation" : "Erase in isolation",
                        detail: tool == .select ? "Select and move the isolated contents. Right-drag orbits around them." : tool == .paint ? "Place blocks beside the isolated contents in this document. Undo restores each completed stroke." : "Remove isolated blocks or objects. Undo restores each completed stroke.",
                        selected: session.selectedPointerTool == tool) { session.chooseIsolateTool(tool) }
                }
            }
            if let entity = editing.selectedEntity {
                HStack(spacing: 4) {
                    IconActionButton("figure.stand",title: "Still",detail: "Inspect the saved pose without animation.",selected: session.modelPlayback.clip == .still) { session.modelPlayback.select(.still) }
                    IconActionButton("waveform.path",title: "Idle animation",detail: "Preview this model's idle motion. Saved entity fields stay unchanged.",enabled: !reduceMotion && editing.isolatedTerrain?.hasAnimatedEntities == true,selected: session.modelPlayback.clip == .idle) { session.modelPlayback.select(.idle) }
                    IconActionButton("bolt.heart",title: "Hurt reaction",detail: "Preview a damage tilt and red flash without changing health or saved fields.",enabled: !reduceMotion && (ResourceKnowledge.entity(entity).health != nil || ResourceKnowledge.entity(entity).maximumHealth != nil),selected: session.modelPlayback.clip == .hurt) { session.modelPlayback.select(.hurt) }
                    IconActionButton(session.modelPlayback.paused ? "play.fill" : "pause.fill",title: session.modelPlayback.paused ? "Play animation" : "Pause animation",detail: "Pause or resume this visual preview.",enabled: !reduceMotion && session.modelPlayback.clip != .still) { session.modelPlayback.toggle() }
                }
            }
        }.disabled(!session.canChangeEditorMode)
            .onChange(of: reduceMotion,initial: true) { _,reduced in if reduced { session.modelPlayback.select(.still) } }
    }
}
