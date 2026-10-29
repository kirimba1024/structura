import Editing
import PixelUI
import Meshing
import SwiftUI

enum ToolSection: String,CaseIterable {
    case blocks = "Blocks",objects = "Objects",search = "Search",wiki = "Wiki",history = "History",files = "Files",structure = "Selection",individual = "Individual",structures = "Structure",diagnostics = "World diagnostics"
    var usesCompactPanel: Bool { self != .individual && self != .structure }
}

extension DocumentSession {
    func openTools(_ section: ToolSection) {
        if section == .blocks { openReplacement(); return }
        showWorkspace(.tools(section))
    }

    func openSearch() {
        if let source = leaveIsolatedWorkspaceForMainMode() { source.openSearch(); return }
        guard WorkspaceCommand.findObjects.enabled(in: self), let editing else { return }
        if toolWorkspace == .search { return }
        endEditorMode()
        editing.choosePointerTool(.select)
        showWorkspace(.scene(.select))
        openTools(.search)
    }

    func closeTools() {
        if replacementShown { replacementShown = false }
        else { showScene() }
    }
}

struct ToolWorkspace: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let section: ToolSection
    var maximumHeight: CGFloat = 420

    static func headerHeight(for section: ToolSection) -> CGFloat {
        Appearance.controlHeight+Appearance.grid*2+(section == .search ? Appearance.grid*2 : Appearance.panelPadding*2)
    }

    var body: some View {
        if section == .individual { IndividualWorkspace(session: session,editing: editing,individual: session.individual) }
        else if section == .blocks { ReplaceSelectionPanel(session: session,editing: editing) }
        else if section == .wiki { WikiWorkspace(session: session,editing: editing,height: maximumHeight) }
        else if section == .structures { StructureHome(session: session) }
        else if section == .structure { selectionWorkspace }
        else { compactTools }
    }

    private var compactTools: some View {
        VStack(spacing: 0) {
            if section == .search {
                PointerTools(editing: editing,session: session).buttons
                    .padding(.horizontal,Appearance.panelPadding).padding(.vertical,Appearance.grid)
            } else {
                PixelActionGroup {
                    if section == .blocks || section == .objects {
                        ApplyModeToggle(editing: editing,session: session,includesApply: false)
                        ApplyModeToggle(editing: editing,session: session).apply
                    } else {
                        Text(section.rawValue).lineLimit(1)
                        if section == .history { Text("\(editing.statusModel.history.entries.count) actions").font(Appearance.note).monospacedDigit() }
                    }
                    IconActionButton("xmark",title: "Close "+section.rawValue.lowercased()+" · Esc",detail: "Return to the scene. Pending input and accepted edits are kept.") { session.closeTools() }
                }.padding(Appearance.panelPadding)
            }
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: maximumHeight) {
                switch section {
                case .diagnostics: CrashReportPanel(session: session,editing: editing)
                case .search:
                    VStack(alignment: .leading,spacing: Appearance.grid) {
                        PixelActionGroup {
                            SearchScopeActions(search: editing.search,editing: editing)

                            IconActionButton("xmark",title: "Close search · Esc",detail: "Return to the scene. The query and results remain available.") { session.closeTools() }
                        }
                        ObjectSearchPanel(search: editing.search,editing: editing,session: session,expanded: true,standalone: true,resultHeight: max(100,maximumHeight-252))
                    }.padding(Appearance.panelPadding)
                case .history: HistoryPanel(editing: editing,expanded: true,maximumRowsHeight: max(44,maximumHeight-Appearance.controlHeight-Appearance.grid*3-Appearance.panelPadding*2),showsHeader: false).padding(8)
                default: EditingPanel(editing: editing,session: session,section: section)
                }
            }
        }.frame(width: Appearance.panelWidth).background(Appearance.paper).border(Appearance.muted,width: 1)
    }

    private var selectionWorkspace: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                IconActionButton("arrow.left",title: "Back to scene · Esc",detail: "Return to the scene. Pending input and accepted edits are kept.") { session.closeTools() }
                Text(section.rawValue)
                Spacer(minLength: 0)
            }.padding(8)
            if let identity = session.selectionIdentity { ObjectIdentityHeader(identity: identity) }
            GeometryReader { geometry in
                ProjectionPanel(projections: editing.projections,session: session,panelWidth: geometry.size.width,
                    previewHeight: max(1,geometry.size.height-(ProjectionPanel.height-ProjectionPanel.defaultPreviewHeight)),allowsExpansion: false)
            }
        }.background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
            .onAppear { editing.projections.rotationPaused = true }
    }
}
