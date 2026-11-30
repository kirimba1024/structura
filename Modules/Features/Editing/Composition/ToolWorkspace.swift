import Editing
import Meshing
import PixelUI
import SwiftUI

enum ToolSection: String, CaseIterable {
    case blocks = "Blocks"
    case selection = "Selection"
    case generation = "Ground and dome"
    case cleanup = "Cleanup"
    case shape = "Shape"
    case layers = "Material layers"
    case space = "Protected space"
    case bounds = "Bounds"
    case projections = "Projections"
    case search = "Search"
    case wiki = "Wiki"
    case history = "History"
    case changedFiles = "Changed files"
    case diagnostics = "World diagnostics"

    static let structureTasks: [Self] = [.cleanup, .shape, .layers, .space]
    var isStructureTask: Bool { Self.structureTasks.contains(self) }
    var taskLabel: String {
        switch self {
        case .layers: "Layers"
        case .space: "Space"
        default: rawValue
        }
    }
}

extension DocumentSession {
    func toggleTools(_ section: ToolSection) {
        if toolWorkspace == section {
            closeTools()
        } else {
            switch section {
            case .search: openSearch()
            case .wiki: openWiki()
            default: openTools(section)
            }
        }
    }

    func openTools(_ section: ToolSection) {
        if section == .projections, !isIsolatedWorkspace { return }
        if section == .bounds {
            guard canChangeEditorMode, editing?.structure != nil, editing?.preview == nil, editing?.structureBoundsUnavailable == nil else { return }
            editing?.structureBoundsEditor.setTrimming(false)
        }
        if section == .blocks {
            openReplacement()
            return
        }
        if section.isStructureTask, !isIsolatedWorkspace {
            openStructureTaskCopy(section)
            return
        }
        showWorkspace(
            .tools(section),
            preservingPreview: section == .generation || section.isStructureTask || section == .projections || section == .changedFiles || section == .wiki)
        if section == .bounds, toolWorkspace == .bounds { startSelecting() }
    }

    func openStructureTaskCopy(_ section: ToolSection) {
        guard section.isStructureTask, canIsolateSelection else { return }
        workshop.captureIsolation(from: self) { child in child.openTools(section) }
    }

    func openSearch() {
        guard WorkspaceCommand.findObjects.enabled(in: self), let editing else { return }
        if toolWorkspace == .search {
            revealSidePanels()
        } else if editing.placement.pinnedCopy, editing.preview?.isPlacement == true, let presented = editing.presentedPreview,
            presented.generation == editing.previewGeneration, presented.edit != nil, !presented.awaitingSurface
        {
            showWorkspace(.tools(.search), preservingPreview: true)
        } else {
            endEditorMode()
            editing.choosePointerTool(.select)
            showScene(tool: .select)
            openTools(.search)
        }
        searchFocusRequest &+= 1
    }

    func closeTools() {
        editing?.closeHistoryInspection()
        if replacementShown, toolWorkspace != .history {
            replacementShown = false
        } else {
            showScene(preservingPreview: true)
            if toolWorkspace == nil { setToolControlsShown(false) }
        }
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
        } else if section == .projections {
            if session.isIsolatedWorkspace, let projections = editing.roomProjectionSession() {
                IsolateProjectionPanel(projections: projections, height: maximumHeight, showsTitle: !toolRailActive)
            }
        } else {
            VStack(spacing: 0) {
                if !toolRailActive {
                    HStack(spacing: Appearance.grid) {
                        Text(section.rawValue).font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                        if section == .history { HistoryActionCount(count: editing.statusModel.history.recordedActions.count) }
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
        case .bounds: StructureBoundsPanel(editing: editing).padding(Appearance.panelPadding)
        case .generation: StructureGenerationPanel(editing: editing, maximumHeight: height)
        case .cleanup, .shape, .layers, .space: SelectionEditor(editing: editing, session: session, section: section, maximumHeight: height)
        case .changedFiles: ChangedFilesReport(editing: editing, session: session, maximumHeight: height)
        case .diagnostics: CrashReportPanel(session: session, editing: editing, maximumHeight: height)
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
                EditingPanel(editing: editing, session: session, section: section)
            }
        }
    }
}
