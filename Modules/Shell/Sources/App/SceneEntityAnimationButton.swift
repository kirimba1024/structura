import Editing
import PixelUI
import SwiftUI

struct SceneEntityAnimationButton: View {
    @Bindable var session: DocumentSession
    let editing: EditingSession
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clips: [ModelPlayback.Clip] {
        ModelPlayback.clips(
            entity: editing.selectedEntity, idleAvailable: session.sceneAnimation.ready != nil, reduceMotion: reduceMotion,
            models: editing.exportMaterials?.objects)
    }
    private var clip: ModelPlayback.Clip {
        session.modelPlayback.entityKey(in: editing) == session.sceneAnimation.target?.key ? session.modelPlayback.clip : .still
    }
    private var unavailable: String? {
        if reduceMotion { return "Reduce Motion is on. The saved pose stays still." }
        if session.sceneAnimation.work.running || session.sceneAnimation.request != SceneEntityAnimation.Request(editing) {
            return "Preparing the selected entity's animation."
        }
        if let failure = session.sceneAnimation.failure { return failure }
        if clips.count < 2 || session.sceneAnimation.target == nil { return "This entity has no supported animation preview." }
        if editing.preview != nil || editing.busy { return "Finish the current edit before playing an animation." }
        return nil
    }

    var body: some View {
        Button {
            let index = clips.firstIndex(of: clip) ?? 0
            session.selectSceneEntityClip(clips[(index + 1) % clips.count])
        } label: {
            ActionIcon(clip == .still ? "play.circle" : clip == .idle ? "repeat" : clip == .hurt ? "heart.fill" : "play.fill")
                .font(.system(size: 16, weight: .medium)).frame(width: 28, height: 28).contentShape(Rectangle())
                .foregroundStyle(.white).shadow(color: .black, radius: 1)
        }
        .buttonStyle(.plain).disabled(unavailable != nil)
        .accessibilityLabel("Entity animation").accessibilityValue(clip.title)
        .hoverHint(
            "Entity animation · \(clip.title)\n"
                + (unavailable ?? "Click to switch creature clips. Right-click to choose or pause. Saved data stays unchanged.")
        )
        .hintPopover(isPresented: $shown) { SceneEntityAnimationPanel(session: session, editing: editing) }
        .contextMenu {
            ForEach(clips, id: \.self) { value in
                Button(value.title) { session.selectSceneEntityClip(value) }
            }
            Button("Animation controls…") { shown = true }
            if clip != .still {
                Button(session.modelPlayback.paused ? "Resume" : "Pause") { session.modelPlayback.toggle() }
            }
        }
        .task(id: reduceMotion ? nil : SceneEntityAnimation.Request(editing)) {
            if reduceMotion {
                session.sceneAnimation.reset()
                session.modelPlayback.select(.still)
                return
            }
            session.sceneAnimation.prepare(in: session)
            await session.sceneAnimation.work.wait()
            if session.modelPlayback.target != nil, session.modelPlayback.entityKey(in: editing) != session.sceneAnimation.target?.key {
                session.modelPlayback.select(.still)
            }
        }
        .onDisappear {
            session.sceneAnimation.reset()
            if session.modelPlayback.target != nil { session.modelPlayback.select(.still) }
        }
        .workspaceToolFrame("control.entity-animation")
    }
}
