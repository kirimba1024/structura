import Editing
import Meshing
import PixelUI
import SwiftUI

enum ToolSection: String, CaseIterable {
    case blocks = "Blocks"
    case selection = "Selection"
    case extrusion = "Extend layer"
    case generation = "Ground and dome"
    case cleanup = "Cleanup"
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
        if section == .cleanup, !isIsolatedWorkspace {
            openCleanupCopy()
            return
        }
        if section == .extrusion { editing?.prepareExtrusion() }
        showWorkspace(.tools(section), preservingPreview: section == .generation || section == .cleanup || section == .files)
    }

    func openCleanupCopy() {
        guard canIsolateSelection else { return }
        workshop.captureIsolation(from: self) { child in child.openTools(.cleanup) }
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
        if replacementShown { replacementShown = false } else { showScene(preservingPreview: true) }
    }
}

struct ToolWorkspace: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let section: ToolSection
    var maximumHeight: CGFloat = 420
    @Environment(\.workspaceToolRailActive) private var toolRailActive

    static func headerHeight(for _: ToolSection) -> CGFloat {
        Appearance.controlHeight + Appearance.panelPadding * 2
    }

    var body: some View {
        if section == .blocks {
            ReplaceSelectionPanel(session: session, editing: editing, maximumHeight: maximumHeight)
        } else if section == .wiki {
            WikiWorkspace(session: session, editing: editing, height: maximumHeight)
        } else {
            VStack(spacing: 0) {
                if !toolRailActive {
                    HStack(spacing: Appearance.grid) {
                        Text(section.rawValue).font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                        if section == .history { HistoryActionCount(count: editing.statusModel.history.entries.count) }
                        IconActionButton(
                            "xmark", title: "Close " + section.rawValue.lowercased() + " · Esc",
                            detail: "Return to the scene. Pending input and accepted edits stay with this document."
                        ) { session.closeTools() }
                    }.padding(Appearance.panelPadding)
                }
                content(height: max(28, maximumHeight - (toolRailActive ? 0 : Self.headerHeight(for: section))))
            }.frame(width: Appearance.panelWidth).background(Appearance.paper)
        }
    }

    @ViewBuilder private func content(height: CGFloat) -> some View {
        switch section {
        case .generation: StructureGenerationPanel(editing: editing, maximumHeight: height)
        case .cleanup: SelectionEditor(editing: editing, session: session, maximumHeight: height)
        case .files: FilesWorkspace(editing: editing, session: session, maximumHeight: height)
        case .history:
            HistoryPanel(
                editing: editing, maximumRowsHeight: max(44, height - 56), showsHeader: false,
                frame: { session.frameHistory($0) }
            ).padding(Appearance.panelPadding)
        case .search:
            ObjectSearchPanel(
                search: editing.search, editing: editing, session: session, expanded: true, standalone: true,
                maximumHeight: max(28, height - Appearance.panelPadding * 2)
            ).padding(Appearance.panelPadding)
        default:
            ContentSizedScrollView(maximumHeight: height) {
                if section == .diagnostics {
                    CrashReportPanel(session: session, editing: editing)
                } else {
                    EditingPanel(editing: editing, session: session, section: section)
                }
            }
        }
    }
}
