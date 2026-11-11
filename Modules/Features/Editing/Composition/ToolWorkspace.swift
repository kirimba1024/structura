import Editing
import Meshing
import PixelUI
import SwiftUI

enum ToolSection: String, CaseIterable {
    case blocks = "Blocks"
    case selection = "Selection"
    case extrusion = "Extrude"
    case objects = "Objects"
    case search = "Search"
    case wiki = "Wiki"
    case history = "History"
    case files = "Files"
    case diagnostics = "World diagnostics"
}

extension DocumentSession {
    func openTools(_ section: ToolSection) {
        if section == .blocks {
            openReplacement()
            return
        }
        showWorkspace(.tools(section))
    }

    func openSearch() {
        if let source = leaveIsolatedWorkspaceForMainMode() {
            source.openSearch()
            return
        }
        guard WorkspaceCommand.findObjects.enabled(in: self), let editing else { return }
        if toolWorkspace == .search { return }
        endEditorMode()
        editing.choosePointerTool(.select)
        showScene(tool: .select)
        openTools(.search)
    }

    func closeTools() {
        editing?.closeHistoryInspection()
        if replacementShown { replacementShown = false } else { showScene() }
    }
}

struct ToolWorkspace: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let section: ToolSection
    var maximumHeight: CGFloat = 420
    @Environment(\.workspaceToolRailActive) private var toolRailActive

    static func headerHeight(for section: ToolSection) -> CGFloat {
        Appearance.controlHeight + Appearance.grid * 2 + (section == .search ? Appearance.grid * 2 : Appearance.panelPadding * 2)
    }

    var body: some View {
        if section == .blocks {
            ReplaceSelectionPanel(session: session, editing: editing, maximumHeight: maximumHeight)
        } else if section == .wiki {
            WikiWorkspace(session: session, editing: editing, height: maximumHeight)
        } else if section == .search {
            VStack(spacing: 0) {
                if !toolRailActive {
                    HStack {
                        Text("Search").font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                        IconActionButton("xmark", title: "Close search · Esc", detail: "Return to the scene. The query and results remain available.") {
                            session.closeTools()
                        }
                    }.padding(Appearance.panelPadding)
                }
                ObjectSearchPanel(
                    search: editing.search, editing: editing, session: session, expanded: true, standalone: true,
                    maximumHeight: max(0, maximumHeight - Appearance.panelPadding * 2 - (toolRailActive ? 0 : Self.headerHeight(for: .search)))
                ).padding(Appearance.panelPadding)
            }.frame(width: Appearance.panelWidth).background(Appearance.paper)
        } else {
            compactTools
        }
    }

    private var compactTools: some View {
        VStack(spacing: 0) {
            if section == .search && !toolRailActive {
                PointerTools(editing: editing, session: session).buttons
                    .padding(.horizontal, Appearance.panelPadding).padding(.vertical, Appearance.grid)
            } else if !toolRailActive {
                PixelActionGroup {
                    Text(section.rawValue).lineLimit(1)
                    if section == .history { HistoryActionCount(count: editing.statusModel.history.entries.count) }
                    IconActionButton(
                        "xmark", title: "Close " + section.rawValue.lowercased() + " · Esc",
                        detail: "Return to the scene. Pending input and accepted edits are kept."
                    ) { session.closeTools() }
                }.padding(Appearance.panelPadding)
            }
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: maximumHeight) {
                switch section {
                case .diagnostics: CrashReportPanel(session: session, editing: editing)
                case .history:
                    HistoryPanel(
                        editing: editing,
                        maximumRowsHeight: max(44, maximumHeight - Appearance.controlHeight - Appearance.grid * 3 - Appearance.panelPadding * 2),
                        showsHeader: false, frame: { session.frameHistory($0) }
                    ).padding(8)
                default: EditingPanel(editing: editing, session: session, section: section)
                }
            }
        }.frame(width: Appearance.panelWidth).background(Appearance.paper).border(Appearance.muted, width: 1)
    }

}
