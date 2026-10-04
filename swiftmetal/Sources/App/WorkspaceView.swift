import SwiftUI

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
    @ObservedObject var session: EditorSession

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let editing = session.editing,session.openingStage == nil {
                    WorkspaceOverlays(session: session,editing: editing)
                    if session.maps.shown { MapWorkspace(session: session) }
                } else {
                    ViewportHost(session: session)
                    if session.openingStage != nil { Appearance.highlight.opacity(0.4).allowsHitTesting(false) }
                    else { welcome }
                }

            }
            if !session.maps.shown,let editing = session.editing,session.openingStage == nil {
                WorkspaceDock(session: session,editing: editing)
            }
            LoadingStatusBar(session: session)
        }.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).disclosureGroupStyle(PixelDisclosureStyle())
            .sheet(item: Binding(get: { session.sheet },set: { value in
                if session.sheet == .exit && value == nil { session.continueEditing() }
                else { session.sheet = value }
            })) { sheet in
                switch sheet {
                case .goTo: GoToSheet(session: session)
                case .controls: ControlsSheet()
                case .backups: BackupSheet(session: session)
                case .issues: IssuesSheet(log: session.issues)
                case .exit: ExitSheet(session: session)
                case .players: PlayersPanel(session: session,players: session.players)
                case .nearby:
                    if let editing = session.editing { NearbyObjectsPanel(session: session,editing: editing,search: editing.search) }
                case .reference:
                    if let guide = session.editing?.exportMaterials?.guide {
                        ResourceGuidePanel(guide: guide,selected: session.editing?.selectedEntity?.id ?? session.editing?.selectionState?.name)
                    }
                }
            }
    }

    private var welcome: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Your Minecraft worlds").font(Appearance.title)
            Text("Open starts in Minecraft’s saves folder.").fixedSize(horizontal: false,vertical: true)
            ForEach(Array(session.worldShortcuts.prefix(6))) { world in
                Button("Open \(world.name)") { session.chooseShortcut(world.url) }
            }
            Button("Browse worlds and structures…") { session.chooseWorld() }
        }.padding(20).frame(maxWidth: 440,alignment: .leading)
            .background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
    }

}
