import Analysis
import Editing
import PixelUI
import QuartzCore
import SwiftUI

extension DocumentSession {
    func openModelStudy() {
        guard canNavigateWorkspace, let editing else { return }
        if isIsolatedWorkspace {
            showScene()
            frameSelection()
            return
        }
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
        projections.orbit = ModelOrbit(azimuth: projections.isEntity ? 215 + yaw : 35)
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
    @Bindable var projections: ProjectionSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        ActionBar(session: session)
                        if projections.isEntity {
                            ModelPlaybackControls(
                                session: session, editing: editing, idleAvailable: !projections.running && projections.model?.motions.isEmpty == false,
                                reduceMotion: reduceMotion,
                                modelRevision: projections.modelRevision
                            ).disabled(projections.running || projections.model == nil).fixedSize(horizontal: true, vertical: true)
                        }
                        Spacer(minLength: 4)
                        IconActionButton("arrow.counterclockwise", title: "Reset view", detail: "Restore a front three-quarter view and fit the object.") {
                            session.resetModelStudyView()
                        }
                        IconActionButton("cube", title: "Edit in scene", detail: "Use the full structure scene with placement and transform handles.") {
                            session.closeModelStudy()
                        }
                        IconActionButton(
                            "xmark", title: "Return to source · Esc",
                            detail: "Return to the same document. Accepted changes, pending input and history stay with their source."
                        ) {
                            session.modelStudyShown = false
                            session.showWorld()
                        }
                    }.padding(.horizontal, 8).padding(.vertical, 4).frame(height: 44).environment(\.pixelOverlayControls, true)
                    ZStack {
                        SelectionModelView(session: session, projections: projections, playback: session.modelPlayback)
                        if projections.running { ProgressView().controlSize(.small) }
                        if projections.model == nil, !projections.running { Text(projections.status).font(Appearance.note).padding(12) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if session.sidePanelsShown { WorkspaceToolDock(session: session, editing: editing, top: 52, externalModel: true) }
            }
            .workspaceToolLayout(in: session)
        }.background(Appearance.paper)
    }

}
