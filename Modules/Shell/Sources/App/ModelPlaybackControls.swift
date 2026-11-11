import Assets
import Editing
import PixelUI
import SwiftUI

struct ModelPlaybackControls: View {
    @Bindable var session: DocumentSession
    let editing: EditingSession
    let idleAvailable: Bool
    let reduceMotion: Bool
    var modelRevision: Int? = nil

    var body: some View {
        PixelActionGroup {
            PixelChoiceMenu(
                selection: Binding(get: { session.modelPlayback.clip }, set: { session.selectModelClip($0, modelRevision: modelRevision) }), values: available,
                label: { $0 == .still ? "Still" : $0 == .idle ? "Idle" : "Hurt" }
            )
            .workspaceToolControl()
            .disabled(reduceMotion).accessibilityLabel("Animation").hoverHint(availabilityHint)
            IconActionButton(
                session.modelPlayback.paused ? "play.fill" : "pause.fill", title: session.modelPlayback.paused ? "Play animation" : "Pause animation",
                detail: "Pause or resume this visual preview. Saved entity data stays unchanged.",
                enabled: !reduceMotion && session.modelPlayback.clip != .still
            ) { session.modelPlayback.toggle() }
            if session.modelPlayback.clip == .hurt {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: session.modelPlayback.paused)) { _ in
                    Slider(
                        value: Binding(
                            get: { session.modelPlayback.time() / ModelPlayback.hurtDuration },
                            set: { session.modelPlayback.seek($0 * ModelPlayback.hurtDuration) }), in: 0...1
                    )
                    .workspaceToolControl()
                    .frame(width: 104).accessibilityLabel("Hurt reaction position").hoverHint("Animation position\nDrag to inspect a paused frame.")
                }
            }
        }
        .onChange(of: reduceMotion, initial: true) { _, reduced in if reduced { session.modelPlayback.select(.still) } }
        .onChange(of: available, initial: true) { _, values in if !values.contains(session.modelPlayback.clip) { session.modelPlayback.select(.still) } }
        .onChange(of: editing.selectionModel.targetVersion, initial: true) { _, _ in
            if session.modelPlayback.clip == .hurt, session.modelPlayback.hurtKey(in: editing) == nil { session.modelPlayback.select(.still) }
        }
        .onChange(of: modelRevision) { _, _ in if session.modelPlayback.clip == .hurt { session.modelPlayback.select(.still) } }
    }

    private var canHurt: Bool {
        editing.selectedEntity.map { ResourceKnowledge.entity($0).health != nil || ResourceKnowledge.entity($0).maximumHealth != nil } ?? false
    }
    private var available: [ModelPlayback.Clip] {
        [.still] + (!reduceMotion && idleAvailable && editing.selectedEntity != nil ? [.idle] : []) + (!reduceMotion && canHurt ? [.hurt] : [])
    }
    var availabilityText: String {
        if reduceMotion { return "Reduce Motion is on. The saved pose stays still. Idle and Hurt previews are unavailable." }
        return "Still shows the saved pose."
            + (idleAvailable ? "\nIdle in this view plays supported Minecraft creature animations." : "\nIdle: this view has no supported idle animation.")
            + (canHurt
                ? "\nHurt previews the selected creature for \(String(format: "%g",ModelPlayback.hurtDuration)) seconds."
                : "\nHurt needs saved health data for this entity.")
            + "\nHealth and saved fields stay unchanged."
    }
    private var availabilityHint: String { "Animation\n" + availabilityText }
}
