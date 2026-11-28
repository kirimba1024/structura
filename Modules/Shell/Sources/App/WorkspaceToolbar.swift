import DataUI
import Document
import Editing
import PixelUI
import SwiftUI
import WorldModel

struct WorkspaceToolbar: View {
    enum Part: String, CaseIterable, Identifiable {
        case returnToSource, editing, dimension, rooms, view
        var id: Self { self }
    }

    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    var acceptsAction: () -> Bool = { true }
    var perform: ((EditorCommand) -> Void)?

    var parts: [Part] {
        var values: [Part] = []
        if showsReturn { values.append(.returnToSource) }
        values.append(.editing)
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
        case .returnToSource:
            IconActionButton(CommandIcon.back.symbol, title: session.returnDocumentTitle, detail: session.returnDocumentDetail) {
                if acceptsAction() { session.showWorld() }
            }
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

    var status: some View {
        HStack(spacing: Appearance.grid) {
            LoadingStatusBar(session: session)
            IssuesButton(log: session.issues) { if acceptsAction() { session.sheet = .issues } }
            if !session.isLocalWorkspace { SceneLightingControls(session: session, acceptsAction: acceptsAction) }
            WorkspaceDocumentContext(session: session, editing: editing, showsReturn: false, compact: true, acceptsAction: acceptsAction)
            PerformanceMonitor(session: session, compact: true)
        }.fixedSize().font(Appearance.note).foregroundStyle(Appearance.ink).environment(\.pixelOverlayControls, false)
    }

    private var showsDimension: Bool { !session.isLocalWorkspace && editing.structure == nil && !session.dimensions.isEmpty }
    private var showsReturn: Bool { session.isWorkshop || editing.isolation != nil && !session.isLocalWorkspace }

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

    var body: some View { PixelActionGroup(columns: 2) { controls }.fixedSize() }

    @ViewBuilder var controls: some View {
        IconActionButton(
            CommandIcon.isolate.symbol, title: "Isolate",
            detail:
                "Open your independent room. Right-click for New, Open and the structure collection. Returning keeps the room's work, camera and selection.",
            selected: session.isIsolatedWorkspace && !session.workshop.isJigsawRoom, disabledReason: session.isolateWorkspaceUnavailable
        ) { if acceptsAction() { session.showIsolate() } }
        .contextMenu {
            Button("New structure") { if acceptsAction() { session.workshop.createEmptyIsolation(from: session) } }
            Button("Open structure in Isolate…") { if acceptsAction() { session.workshop.openFile() } }
            Button("Structure collection…") { if acceptsAction() { session.workshop.browseCollection() } }
        }.disabled(session.workshop.busy)
        IconActionButton(
            CommandIcon.jigsaw.symbol, title: "Jigsaw",
            detail: "Open a prepared Jigsaw pack, inspect its assembly and roll the dice for another variation. Returning keeps the current view.",
            enabled: session.canChangeEditorMode, selected: session.workshop.isJigsawRoom
        ) { if acceptsAction() { session.showJigsaw() } }
    }
}
