import Analysis
import Assets
import Editing
import PixelUI
import QuartzCore
import SwiftUI

extension DocumentSession {
    func openModelStudy() {
        guard canNavigateWorkspace,let editing else { return }
        if isIsolatedWorkspace { showScene(); frameSelection(); return }
        if editing.selectionRequest != nil || editing.virtualStructure != nil {
            isolateSelection()
            return
        }
        showScene()
        releaseInput()
        editing.projections.preservesEntityPose = true
        editing.projections.shown = true
        editing.projections.mode = .model
        editing.projections.rotationPaused = true
        resetModelStudyView()
        modelPlayback.select(.still)
        modelStudyShown = true
    }
    func resetModelStudyView() {
        guard let projections = editing?.projections else { return }
        let yaw = Double(editing?.sceneEntity?.yaw ?? 0)
        projections.orbit = ModelOrbit(azimuth: projections.isEntity ? 215+yaw : 35)
    }
    func closeModelStudy() {
        modelStudyShown = false
        modelPlayback.select(.still)
        showScene()
        frameSelection()
    }
}

struct ModelStudyWorkspace: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @ObservedObject var projections: ProjectionSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    WorkspaceDocumentContext(session: session,editing: editing,showsReturn: false)
                    if let context = session.dataEditor {
                        PixelActionGroup {
                            IconActionButton("arrow.left",title: "Back to inspector",detail: "Keep pending input with this object and return to its inspector.") { session.closeDataEditor() }

                        }.padding(8)
                        DataWorkspace(session: session,editing: editing,players: session.players,context: context).id(context.id)
                    } else {
                        WorkspaceInspector(session: session,editing: editing,height: max(1,geometry.size.height-WorkspaceDocumentContext.height),showsDocumentContext: false,externalModel: true)
                    }
                }.frame(width: Appearance.panelWidth).background(Appearance.paper)
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        ActionBar(session: session)
                        if projections.isEntity {
                            IconActionButton("figure.stand",title: "Still",detail: "Inspect the saved pose without animation.",selected: session.modelPlayback.clip == .still) { session.modelPlayback.select(.still) }
                            IconActionButton("waveform.path",title: "Idle animation",detail: "Preview the idle motion supported by this model. Saved entity data stays unchanged.",enabled: !reduceMotion && !((projections.model?.motions.isEmpty) ?? true),selected: session.modelPlayback.clip == .idle) { session.modelPlayback.select(.idle) }
                            IconActionButton("bolt.heart",title: "Hurt reaction",detail: "Preview the red damage overlay. Health and saved fields stay unchanged.",enabled: !reduceMotion && !projections.running && projections.model != nil && canHurt,selected: session.modelPlayback.clip == .hurt) { session.selectModelClip(.hurt,modelRevision: projections.modelRevision) }
                            IconActionButton(session.modelPlayback.paused ? "play.fill" : "pause.fill",title: session.modelPlayback.paused ? "Play animation" : "Pause animation",detail: "Pause or resume the preview without rotating the camera.",enabled: session.modelPlayback.clip != .still && !reduceMotion) { session.modelPlayback.toggle() }
                            if session.modelPlayback.clip == .hurt {
                                TimelineView(.animation(minimumInterval: 1/30,paused: session.modelPlayback.paused)) { _ in
                                    Slider(value: Binding(get: { session.modelPlayback.time()/ModelPlayback.hurtDuration },set: { session.modelPlayback.seek($0*ModelPlayback.hurtDuration) }),in: 0...1)
                                        .frame(maxWidth: 160).accessibilityLabel("Hurt reaction position").hoverHint("Animation position\nDrag to inspect a paused frame.")
                                }
                            }
                        }
                        Spacer(minLength: 4)
                        IconActionButton("arrow.counterclockwise",title: "Reset view",detail: "Restore a front three-quarter view and fit the object.") { session.resetModelStudyView() }
                        IconActionButton("cube",title: "Edit in scene",detail: "Use the full structure scene with placement and transform handles.") { session.closeModelStudy() }
                        IconActionButton("xmark",title: "Return to source · Esc",detail: "Return to the same document. Accepted changes, pending input and history stay with their source.") { session.modelStudyShown = false; session.showWorld() }
                    }.padding(8).frame(height: 44).background(Appearance.paper)
                    ZStack {
                        SelectionModelView(session: session,projections: projections,playback: session.modelPlayback)
                        if projections.running { ProgressView().controlSize(.small) }
                        if projections.model == nil,!projections.running { Text(projections.status).font(Appearance.note).padding(12) }
                    }.frame(maxWidth: .infinity,maxHeight: .infinity)
                }
            }
        }.background(Appearance.paper)
            .onChange(of: reduceMotion,initial: true) { _,reduced in if reduced { session.modelPlayback.select(.still) } }
    }

    private var canHurt: Bool { editing.selectedEntity.map { ResourceKnowledge.entity($0).health != nil || ResourceKnowledge.entity($0).maximumHealth != nil } ?? false }
}
