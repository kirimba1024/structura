import Assets
import Editing
import Meshing
import PixelUI
import SwiftUI

struct ModelPlaybackControls: View {
    @Bindable var session: DocumentSession
    let editing: EditingSession
    let animationReady: Bool
    let reduceMotion: Bool
    var modelRevision: Int? = nil
    var scene = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !session.modelPlayback.playing)) { _ in controls }
            .onChange(of: reduceMotion, initial: true) { _, reduced in if reduced { session.modelPlayback.select(.still) } }
            .onChange(of: available, initial: true) { _, values in if !values.contains(session.modelPlayback.clip) { session.modelPlayback.select(.still) } }
            .onChange(of: editing.selectionModel.targetVersion, initial: true) { _, _ in
                if session.modelPlayback.target != nil, session.modelPlayback.entityKey(in: editing) == nil { session.modelPlayback.select(.still) }
            }
            .onChange(of: modelRevision) { _, _ in
                if session.modelPlayback.target?.modelRevision != modelRevision, session.modelPlayback.target != nil { session.modelPlayback.select(.still) }
            }
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 4) {
            PixelActionGroup {
                PixelChoiceMenu(
                    selection: Binding(get: { session.modelPlayback.clip }, set: { select($0) }),
                    values: available, label: { ModelPlayback.title($0, entity: editing.selectedEntity) }, title: "Animation"
                )
                .workspaceToolControl().frame(maxWidth: .infinity)
                .disabled(reduceMotion).accessibilityLabel("Animation").hoverHint(availabilityHint)
                IconActionButton(
                    session.modelPlayback.playing ? "pause.fill" : "play.fill", title: session.modelPlayback.playing ? "Pause animation" : "Play animation",
                    detail: "Pause or resume this visual preview. Saved entity data stays unchanged.", enabled: enabled
                ) { session.modelPlayback.toggle() }
                PixelChoiceMenu(
                    selection: Binding(get: { session.modelPlayback.speed }, set: { session.modelPlayback.setSpeed($0) }),
                    values: [0.25, 0.5, 1, 2], label: { "×" + String(format: "%g", $0) }, title: "Animation speed"
                )
                .workspaceToolControl().disabled(!enabled).accessibilityLabel("Animation speed")
                .hoverHint("Animation speed\nChange playback speed without changing the camera or textures.")
                IconActionButton(
                    "repeat", title: "Loop animation", detail: "Repeat the selected clip.", enabled: enabled,
                    selected: session.modelPlayback.looping
                ) { session.modelPlayback.toggleLoop() }
            }
            if session.modelPlayback.clip != .still {
                PixelActionGroup {
                    IconActionButton("backward.frame", title: "Previous tick", detail: "Pause and move back one Minecraft tick.", enabled: enabled) {
                        session.modelPlayback.step(-1)
                    }
                    HStack(spacing: Appearance.grid) {
                        Slider(
                            value: Binding(get: { session.modelPlayback.position }, set: { session.modelPlayback.seek($0) }),
                            in: 0...session.modelPlayback.duration
                        )
                        .workspaceToolControl().disabled(!enabled).accessibilityLabel("Animation position")
                        .accessibilityValue(positionText).frame(width: 96)
                        .hoverHint("Animation position\nDrag to inspect a paused frame.")
                        Text(positionText).font(Appearance.note).monospacedDigit().fixedSize()
                            .hoverHint(
                                "Animation position · \(positionText)\nCurrent preview time and clip duration in seconds. Saved entity data stays unchanged.")
                    }
                    IconActionButton("forward.frame", title: "Next tick", detail: "Pause and advance one Minecraft tick.", enabled: enabled) {
                        session.modelPlayback.step(1)
                    }
                }
            }
        }
    }
    private func select(_ clip: ModelPlayback.Clip) {
        if scene { session.selectSceneEntityClip(clip) } else { session.selectModelClip(clip, modelRevision: modelRevision) }
    }
    private var enabled: Bool { !reduceMotion && session.modelPlayback.clip != .still }
    private var positionText: String { String(format: "%.2f / %.2f s", session.modelPlayback.position, session.modelPlayback.duration) }
    private var available: [ModelPlayback.Clip] {
        ModelPlayback.clips(
            entity: editing.selectedEntity, animationReady: animationReady, reduceMotion: reduceMotion, models: editing.exportMaterials?.objects)
    }
    var availabilityText: String {
        if reduceMotion { return "Reduce Motion is on. The saved pose stays still. Animation previews are unavailable." }
        let clips = available
        if clips.count == 1 { return "This view has no supported creature animation. Still shows the saved pose." }
        if !animationReady { return "Motion previews are not ready. Still shows the saved pose." }
        var text = "Still shows the saved pose. Clips preview the selected creature without changing saved data."
        if clips.contains(.idle), let note = EntityAnimationClips.approximationNote(entity: editing.selectedEntity) {
            text += "\nApproximate idle: " + note
        }
        if let hint = ModelPlayback.idleUnavailableHint(clips: clips) {
            text += "\n" + hint
        } else if !clips.contains(.idle) {
            text += "\nThis view has no supported idle animation."
        }
        return text
    }
    private var availabilityHint: String { "Animation\n" + availabilityText }
}
