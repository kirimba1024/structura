import DataUI
import PixelUI
import Meshing
import Streaming
import SwiftUI
import AppKit

struct Crosshair: View {
    var body: some View {
        ZStack {
            Rectangle().frame(width: 16,height: 2)
            Rectangle().frame(width: 2,height: 16)
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.7),radius: 0,x: 1,y: 1)
        .frame(maxWidth: .infinity,maxHeight: .infinity)
    }
}

struct WorkspaceView: View {
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let editing = session.editing,session.openingStage == nil {
                    Group {
                        if session.modelStudyShown { ModelStudyWorkspace(session: session,editing: editing,projections: editing.projections) }
                        else { WorkspaceOverlays(session: session,editing: editing) }
                    }.hoverHintsEnabled(!session.maps.shown)
                    switch session.destination {
                    case .scene: EmptyView()
                    case .map: MapWorkspace(session: session)
                    case .tools,.data: EmptyView()
                    }
                } else {
                    ViewportHost(session: session)
                    if session.editing == nil { welcome }
                    else {
                        Appearance.highlight.opacity(0.4).allowsHitTesting(false)
                        OpeningProgressNotice(session: session).frame(width: 360).padding(16)
                    }
                }

            }
        }.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).disclosureGroupStyle(PixelDisclosureStyle())
            .overlay(alignment: .top) {
                if session.editing != nil,let failure = session.openingFailure {
                    OpeningFailureNotice(session: session,failure: failure).frame(maxWidth: 480).padding(.horizontal,12).padding(.top,56)
                }
            }
            .hoverHints()
            .onExitCommand {
                let opening = session.workshop.opening ?? session
                if opening.openingStage != nil { opening.cancelOpening() }
                else { session.escapeWorkspace() }
            }
            .sheet(item: Binding(get: { session.sheet },set: { value in
                if session.sheet == .exit && value == nil { session.exit.continueEditing() }
                else { session.sheet = value }
            })) { sheet in
                Group { switch sheet {
                case .goTo: GoToSheet(session: session)
                case .controls: ControlsSheet()
                case .issues: IssuesSheet(log: session.issues,editing: session.editing,center: TerrainCoordinator.center(at: session.camera.position))
                case .exit: ExitSheet(session: session.applicationRoot)
                case .players: PlayersPanel(session: session,players: session.players)
                case .drafts:
                    if let editing = session.editing { PendingNBTDraftsPanel(session: session,drafts: editing.objectModel.drafts) }
                case .nearby:
                    if let editing = session.editing { NearbyObjectsPanel(session: session,editing: editing,search: editing.search) }
                case .reference:
                    if let guide = session.editing?.exportMaterials?.guide {
                        ResourceGuidePanel(guide: guide,selected: session.editing?.selectedEntity?.id ?? session.editing?.selectionModel.selectionState?.name,materials: session.editing?.exportMaterials,failed: { session.issues.report("Resource reference: "+$0.localizedDescription) },export: session.exportTexture)
                    }
                } }.toggleStyle(PixelToggleStyle()).hoverHints()
            }
    }

    var welcome: some View { WelcomeScreen(session: session) }

}

struct OpeningFailureNotice: View {
    let session: DocumentSession
    let failure: DocumentOpenFailure

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                Text("Could not open "+failure.name).font(Appearance.body).lineLimit(2)
                Spacer(minLength: 0)
                Button { session.dismissOpeningFailure() } label: { Image(systemName: "xmark") }
                    .frame(width: 28).accessibilityLabel("Dismiss opening error").hoverHint("Dismiss opening error\nKeep the current document and return to work.")
            }
            Text(failure.message).font(Appearance.note).lineLimit(5).textSelection(.enabled).hoverHint(failure.message)
            HStack(spacing: 4) {
                IconActionButton("arrow.clockwise",title:"Retry",detail:"Retry opening the document that failed. The previous document remains available if opening fails again.") { session.retryOpening() }
                IconActionButton("folder",title:"Browse…",detail:"Choose another world or structure to open. The previous document stays available until opening succeeds.") { session.chooseWorld() }.accessibilityLabel("Choose another file")
                IconActionButton("exclamationmark.triangle",title:"Details",detail:"Open Issues for the reason opening failed and available recovery details.") { session.sheet = .issues }
            }.buttonStyle(PixelButtonStyle(expands: true))
        }.padding(12).foregroundStyle(Appearance.ink).background(Appearance.paper).border(Appearance.muted)
    }
}
