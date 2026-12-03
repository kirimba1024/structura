import DataUI
import Document
import Editing
import PixelUI
import SwiftUI
import WorldModel

enum WorkspaceToolCommand: Hashable {
    case fly
    case pointer(PointerTool)
    case search, wiki, bounds, projections, history

    static var tools: [Self] { [.fly] + PointerTool.allCases.map(Self.pointer) }

    @MainActor static func sections(in editing: EditingSession, isIsolated: Bool) -> [Self] {
        [.search, .wiki] + (editing.structure == nil ? [] : [.bounds]) + (isIsolated ? [.projections] : []) + [.history]
    }

    var anchor: String {
        switch self {
        case .fly: "Fly"
        case .pointer(let tool): tool.rawValue
        case .search: "Search"
        case .wiki: "Wiki"
        case .bounds: "Bounds"
        case .projections: ToolSection.projections.rawValue
        case .history: "History"
        }
    }

    var title: String {
        switch self {
        case .fly: "Fly · Tab"
        case .bounds: "Structure bounds"
        default: anchor
        }
    }

    private var symbol: String {
        switch self {
        case .fly: CommandIcon.fly.symbol
        case .pointer(.select): CommandIcon.select.symbol
        case .pointer(.paint): CommandIcon.paint.symbol
        case .pointer(.erase): CommandIcon.erase.symbol
        case .pointer(.terrain): CommandIcon.terrain.symbol
        case .search: CommandIcon.search.symbol
        case .wiki: CommandIcon.wiki.symbol
        case .bounds: CommandIcon.bounds.symbol
        case .projections: CommandIcon.projection.symbol
        case .history: CommandIcon.history.symbol
        }
    }

    private var detail: String {
        switch self {
        case .fly:
            "Explore with the mouse and WASD. E and Q move up and down. Tab returns to editing with the current selection and pending work."
        case .pointer(.select):
            "Choose blocks, regions or entities. Right-click or press I for selection actions. Shift-click extends a block selection. Triple-click frames the target."
        case .pointer(.paint):
            "Choose a resource, then click or drag in the scene to place or replace it. Each completed gesture can be undone. Switching tools cancels the unfinished edit."
        case .pointer(.erase):
            "Remove blocks, creatures or dropped items with a brush. Players are kept. Undo restores the stroke."
        case .pointer(.terrain):
            "Raise, lower, level or smooth the ground. Each completed stroke can be undone."
        case .search:
            "Find supported objects in the active document by name, ID or UUID, then go to a result."
        case .wiki:
            "Read Minecraft reference articles here. Open the website with the Web command."
        case .bounds:
            "Resize the structure's working volume. Drag its faces or enter an exact size. Trim contents previews removals in red."
        case .projections:
            "Open the six views and volume layer controls for this Isolate."
        case .history:
            "Review the document's accepted actions and Undo or Redo."
        }
    }

    private var section: ToolSection? {
        switch self {
        case .search: .search
        case .wiki: .wiki
        case .bounds: .bounds
        case .projections: .projections
        case .history: .history
        default: nil
        }
    }

    @MainActor func selected(in session: DocumentSession) -> Bool {
        switch self {
        case .fly: session.isFlying
        case .pointer(let tool): !session.isFlying && session.toolWorkspace == nil && session.showsScene && session.selectedPointerTool == tool
        case .search: !session.isFlying && session.editorMode == .search
        case .wiki: !session.isFlying && session.editorMode == .wiki
        default: session.toolWorkspace == section
        }
    }

    @MainActor func disabledReason(in session: DocumentSession) -> String? {
        switch self {
        case .fly: session.flyUnavailable
        case .pointer: session.editorModeUnavailable()
        case .search: WorkspaceCommand.findObjects.disabledReason(in: session)
        case .wiki: session.wikiUnavailable
        case .bounds:
            session.editing?.structureBoundsUnavailable ?? (session.editing?.preview != nil ? "Apply or cancel the current preview first" : nil)
        case .projections, .history:
            session.canNavigateWorkspace ? nil : "Open an active document first"
        }
    }

    @MainActor func perform(in session: DocumentSession) {
        guard disabledReason(in: session) == nil else { return }
        switch self {
        case .fly: session.chooseFly()
        case .pointer(let tool):
            if tool != .select, selected(in: session), session.activeToolControlsContext == anchor, session.canChangeEditorMode {
                session.toggleToolControls()
            } else {
                session.choosePointerTool(tool)
            }
        case .search, .wiki:
            let closing = session.toolWorkspace == section
            if let section { session.toggleTools(section) }
            if !closing { session.startSelecting() }
        default: if let section { session.toggleTools(section) }
        }
    }

    @MainActor func button(in session: DocumentSession, acceptsAction: @escaping () -> Bool) -> some View {
        let selected = selected(in: session)
        return IconActionButton(symbol, title: title, detail: detail, selected: selected, disabledReason: disabledReason(in: session)) {
            if acceptsAction() { perform(in: session) }
        }
        .accessibilityLabel(self == .fly ? anchor : title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .workspaceToolFrame("anchor." + anchor)
    }
}

struct WorkspaceToolbar: View {
    enum Part: String, CaseIterable, Identifiable {
        case tools, sections, editing, dimension, rooms, view
        var id: Self { self }
    }

    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    var acceptsAction: () -> Bool = { true }
    var perform: ((EditorCommand) -> Void)?

    var parts: [Part] {
        var values: [Part] = [.tools, .sections, .editing]
        if showsDimension { values.append(.dimension) }
        values.append(contentsOf: [.rooms, .view])
        return values
    }

    var body: some View {
        HStack(spacing: Appearance.grid) {
            ForEach(parts) { control($0) }
            status
        }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .font(Appearance.note).environment(\.pixelOverlayControls, false)
    }

    @ViewBuilder func control(_ part: Part) -> some View {
        switch part {
        case .tools, .sections:
            HStack(spacing: Appearance.grid) {
                ForEach(commands(part), id: \.self) { command in
                    command.button(in: session, acceptsAction: acceptsAction)
                }
            }.fixedSize()
        case .editing:
            ActionBar(session: session, acceptsAction: acceptsAction, perform: perform).unframed
        case .dimension:
            dimensionControl
        case .rooms:
            HStack(spacing: Appearance.grid) { WorkspaceRoomControls(session: session, acceptsAction: acceptsAction).controls }.fixedSize()
        case .view:
            HStack(spacing: Appearance.grid) {
                SceneModeControls(session: session, acceptsAction: acceptsAction).controls
            }.fixedSize()
        }
    }

    func commands(_ part: Part) -> [WorkspaceToolCommand] {
        switch part {
        case .tools: WorkspaceToolCommand.tools
        case .sections: WorkspaceToolCommand.sections(in: editing, isIsolated: session.isIsolatedWorkspace)
        default: []
        }
    }

    var status: some View {
        HStack(spacing: Appearance.grid) {
            LoadingStatusBar(session: session)
            IssuesButton(log: session.issues) { if acceptsAction() { session.sheet = .issues } }
            if !session.isLocalWorkspace { SceneLightingControls(session: session, acceptsAction: acceptsAction) }
            WorkspaceDocumentContext(session: session, editing: editing, compact: true, acceptsAction: acceptsAction)
            PerformanceMonitor(session: session, compact: true)
        }.fixedSize().font(Appearance.note).foregroundStyle(Appearance.ink).environment(\.pixelOverlayControls, false)
    }

    private var showsDimension: Bool { !session.isLocalWorkspace && editing.structure == nil && !session.dimensions.isEmpty }
    private var dimensionControl: some View {
        PixelPicker(
            title: "Dimension",
            selection: Binding(
                get: { session.dimensionID },
                set: { id in
                    guard acceptsAction() else { return }
                    if id != session.dimensionID, let dimension = session.dimensions.first(where: { $0.id == id }) {
                        session.chooseShortcut(dimension.storage)
                    }
                }), values: session.dimensions.map(\.id), label: { id in session.dimensions.first(where: { $0.id == id })?.name ?? id }, prominent: true
        ).fixedSize().disabled(!session.canChangeEditorMode)
            .hoverHint(
                "Dimension · \(session.dimensions.first(where: { $0.id == session.dimensionID })?.name ?? session.dimensionID)\nSwitch between the world's available dimensions. Pending changes are reviewed before leaving."
            )
    }
}

struct WorkspaceRoomControls: View {
    @Bindable var session: DocumentSession
    var acceptsAction: () -> Bool = { true }

    var body: some View { PixelActionGroup(columns: 3) { controls }.fixedSize() }

    @ViewBuilder var controls: some View {
        IconActionButton(
            "globe", title: "World",
            detail: "Switch to the open Minecraft world or choose a world to open.",
            selected: !session.workshop.active && session.editing != nil && session.editing?.structure == nil,
            disabledReason: session.roomSwitchUnavailable
        ) { if acceptsAction() { session.showWorldWorkspace() } }
        IconActionButton(
            CommandIcon.isolate.symbol, title: "Isolate",
            detail:
                "Open your independent room. Right-click for New, Open and Structures. Returning keeps the room's work, camera and selection.",
            selected: session.isIsolatedWorkspace && !session.workshop.isJigsawRoom, disabledReason: session.roomSwitchUnavailable
        ) { if acceptsAction() { session.showIsolate() } }
        .contextMenu {
            Button("New structure") { if acceptsAction() { session.workshop.createEmptyIsolation(from: session) } }
            Button("Open structure in Isolate…") { if acceptsAction() { session.workshop.openFile() } }
            Button("Structures…") { if acceptsAction() { session.workshop.browseCollection() } }
        }.disabled(session.workshop.busy)
        IconActionButton(
            CommandIcon.jigsaw.symbol, title: "Jigsaw",
            detail: "Open a prepared Jigsaw pack, inspect its assembly and roll the dice for another variation. Returning keeps the current view.",
            selected: session.workshop.isJigsawRoom, disabledReason: session.roomSwitchUnavailable
        ) { if acceptsAction(), !session.workshop.isJigsawRoom { session.showJigsaw() } }
    }
}
