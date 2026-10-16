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
            if let editing = session.editing,session.openingStage == nil,let message = editing.saveRestriction {
                SaveRestrictionNotice(message: message,export: { editing.exportSelection() },canExport: editing.selection != nil && !editing.busy && !editing.fileBusy)
            }
            ZStack(alignment: .topLeading) {
                if let editing = session.editing,session.openingStage == nil {
                    WorkspaceOverlays(session: session,editing: editing)
                        .allowsHitTesting(session.dataEditor == nil)
                        .accessibilityHidden(session.dataEditor != nil)
                    switch session.destination {
                    case .scene: EmptyView()
                    case .map: MapWorkspace(session: session)
                    case .tools(let section): ToolWorkspace(session: session,editing: editing,section: section)
                    case .data(let context):
                        DataWorkspace(session: session,editing: editing,players: session.players,context: context).id(context.id)
                    }
                } else {
                    ViewportHost(session: session)
                    if session.openingStage != nil { Appearance.highlight.opacity(0.4).allowsHitTesting(false) }
                    else { welcome }
                }

            }
            if session.showsScene,let editing = session.editing,session.openingStage == nil {
                WorkspaceDock(session: session,editing: editing)
            }
            LoadingStatusBar(session: session)
        }.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).disclosureGroupStyle(PixelDisclosureStyle())
            .onExitCommand { session.escapeWorkspace() }
            .sheet(item: Binding(get: { session.sheet },set: { value in
                if session.sheet == .exit && value == nil { session.exit.continueEditing() }
                else { session.sheet = value }
            })) { sheet in
                switch sheet {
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
                        ResourceGuidePanel(guide: guide,selected: session.editing?.selectedEntity?.id ?? session.editing?.selectionModel.selectionState?.name)
                    }
                }
            }
    }

    private var welcome: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Your Minecraft worlds").font(Appearance.title)
            Text("Open starts in Minecraft’s saves folder.").fixedSize(horizontal: false,vertical: true)
            ForEach(Array(session.catalog.worldShortcuts.prefix(6))) { world in
                Button("Open \(world.name)") { session.chooseShortcut(world.url) }
            }
            Button("Browse worlds and structures…") { session.chooseWorld() }
            Button("New structure…") { session.workshop.createEmpty() }
        }.padding(20).frame(maxWidth: 440,alignment: .leading)
            .background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
    }

}
