import Editing
import PixelUI
import Meshing
import SwiftUI

enum ToolSection: String,CaseIterable { case blocks = "Blocks",objects = "Objects",search = "Search",history = "History",files = "Files",structure = "Selection",individual = "Individual",structures = "Structure",diagnostics = "World diagnostics" }

extension DocumentSession {
    func openTools(_ section: ToolSection) {
        showWorkspace(.tools(section))
    }

    func openSearch() {
        guard WorkspaceCommand.findObjects.enabled(in: self), let editing else { return }
        if toolWorkspace == .search { return }
        endEditorMode()
        editing.choosePointerTool(.select)
        showWorkspace(.scene(.select))
        openTools(.search)
    }

    func closeTools() { showScene() }
}

struct ToolWorkspace: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let section: ToolSection

    var body: some View {
        if section == .individual { IndividualWorkspace(session: session,editing: editing,individual: session.individual) }
        else if section == .structures { StructureHome(session: session) }
        else { tools }
    }

    private var tools: some View {
        VStack(spacing: 0) {
            if section == .search { PointerTools(editing: editing, session: session, includesApplyMode: false).buttons.padding(8) }
            HStack(spacing: 8) {
                IconActionButton("arrow.left",title: "Back to scene · Esc",detail: "Return to the scene. Pending input and accepted edits are kept.") { session.closeTools() }.frame(width: 28)
                Text(section.rawValue).font(Appearance.body)
                Spacer()
                if section == .blocks || section == .objects { ApplyModeToggle(editing: editing) }
            }.padding(8).frame(height: 48)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            if section == .blocks || section == .objects || section == .structure,let identity = session.selectionIdentity {
                ObjectIdentityHeader(identity: identity)
            }
            if section == .structure {
                GeometryReader { geometry in
                    ProjectionPanel(projections: editing.projections,session: session,panelWidth: geometry.size.width,previewHeight: max(1,geometry.size.height-(ProjectionPanel.height-ProjectionPanel.defaultPreviewHeight)),allowsExpansion: false)
                }
            } else if section == .search {
                GeometryReader { geometry in
                    ScrollView {
                        ObjectSearchPanel(search: editing.search, editing: editing, session: session, expanded: true, fillsSpace: true,
                            standalone: true, resultHeight: max(100, geometry.size.height - 250)).padding(8)
                    }
                }
            } else if section == .diagnostics { ScrollView { CrashReportPanel(session: session,editing: editing) } }
            else if section == .history { HistoryPanel(editing: editing,expanded: true,fillsSpace: true).padding(8) }
            else { ScrollView {
                EditingPanel(editing: editing,session: session,section: section)
                    .frame(maxWidth: section == .objects || section == .history ? 1100 : 640,alignment: .leading)
                    .frame(maxWidth: .infinity,alignment: .leading)
            } }
        }.background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
            .onAppear { if section == .structure { editing.projections.rotationPaused = true } }
    }
}
