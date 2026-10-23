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
                    WorkspaceOverlays(session: session,editing: editing)
                    switch session.destination {
                    case .scene: EmptyView()
                    case .map: MapWorkspace(session: session)
                    case .tools,.data: EmptyView()
                    }
                } else {
                    ViewportHost(session: session)
                    if session.openingStage != nil { Appearance.highlight.opacity(0.4).allowsHitTesting(false) }
                    else { welcome }
                }

            }
            if !session.maps.shown,let editing = session.editing,session.openingStage == nil {
                WorkspaceDock(session: session,editing: editing)
            }
            if session.editing == nil || session.openingStage != nil { LoadingStatusBar(session: session).frame(height: Appearance.statusHeight) }
        }.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).disclosureGroupStyle(PixelDisclosureStyle())
            .overlay(alignment: .bottom) {
                if let editing = session.editing,session.openingStage == nil,let message = editing.saveNotice {
                    SaveRestrictionNotice(message: message,export: { editing.exportSelection() },canExport: editing.selection != nil && !editing.busy && !editing.fileBusy,showsMessage: true)
                        .padding(.horizontal,session.scenePanelWidth+8).padding(.bottom,Appearance.dockHeight+8)
                }
            }
            .overlay(alignment: .top) {
                if session.editing != nil,let failure = session.openingFailure {
                    OpeningFailureNotice(session: session,failure: failure).frame(maxWidth: 480).padding(.horizontal,12).padding(.top,56)
                }
            }
            .hoverHints()
            .onExitCommand { session.escapeWorkspace() }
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
                        ResourceGuidePanel(guide: guide,selected: session.editing?.selectedEntity?.id ?? session.editing?.selectionModel.selectionState?.name,materials: session.editing?.exportMaterials)
                    }
                } }.hoverHints()
            }
    }

    var welcome: some View {
        GeometryReader { geometry in
            ScrollView {
                welcomeContents.frame(maxWidth: .infinity,minHeight: geometry.size.height)
            }
        }
    }

    private var welcomeContents: some View {
        VStack(alignment: .leading,spacing: 8) {
            if let failure = session.openingFailure {
                OpeningFailureNotice(session: session,failure: failure)
            } else {
                Text("Build something").font(Appearance.title)
                HStack(spacing: Appearance.grid) {
                    IconActionButton("plus.square",title:"New structure…",detail:"Open a separate empty structure with a build grid. No blocks are added to the source world.") { session.workshop.createEmpty() }
                    IconActionButton("folder",title:"Browse worlds and structures…",detail:"Choose a world or structure file to open. Unsaved work is reviewed before switching documents.") { session.chooseWorld() }
                    if session.client == nil {
                        IconActionButton("shippingbox",title:"Choose Minecraft client…",detail:"Choose an installed Minecraft client for textures and models. This does not download files or change the world.") { session.chooseClient() }
                    }
                }
                if session.client == nil {
                    PanelNote("Choose an installed Java client for textures.")
                }
                ForEach(Array(session.catalog.worldShortcuts.prefix(6))) { world in
                    HStack(spacing: Appearance.grid) {
                        IconActionButton("folder",title: "Open \(world.name)",detail: "Open this recent world or structure. Unsaved work is reviewed before switching documents.") { session.chooseShortcut(world.url) }
                        Text(world.name).lineLimit(1)
                    }
                }
                PanelNote("B: Paint · ⌘Z: Undo · ⌘S: Save")
            }
        }.padding(12).frame(width: Appearance.panelWidth,alignment: .leading).fixedSize(horizontal: false,vertical: true).background(Appearance.paper)
    }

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
