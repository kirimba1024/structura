import DataUI
import Document
import Editing
import PixelUI
import SwiftUI
import WorldModel

struct WorkspaceToolbar: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Appearance.grid) {
                returnControl
                ActionBar(session: session)
                locationControls(maximumDimensionWidth: 240)
                LoadingStatusBar(session: session)
                IssuesButton(log: session.issues) { session.sheet = .issues }
                detailControls
            }.fixedSize()
            PixelActionLayout {
                returnControl
                ActionBar(session: session)
                dimensionControl(maximumWidth: 112)
                WorkspaceRoomControls(session: session)
                LoadingStatusBar(session: session, compact: true)
                IssuesButton(log: session.issues) { session.sheet = .issues }
                viewControls
                WorkspaceDocumentContext(session: session, editing: editing, showsReturn: false, compact: true)
                PerformanceMonitor(session: session, compact: true)
            }
        }.fixedSize(horizontal: false, vertical: true).frame(minHeight: Appearance.controlHeight + Appearance.grid * 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(Appearance.note).environment(\.pixelOverlayControls, true)
    }

    private func locationControls(maximumDimensionWidth: CGFloat) -> some View {
        HStack(spacing: Appearance.grid) {
            dimensionControl(maximumWidth: maximumDimensionWidth)
            WorkspaceRoomControls(session: session)
        }.fixedSize()
    }

    @ViewBuilder private func dimensionControl(maximumWidth: CGFloat) -> some View {
        if !session.isLocalWorkspace, editing.structure == nil, !session.dimensions.isEmpty {
            PixelPicker(
                title: "Dimension",
                selection: Binding(
                    get: { session.dimensionID },
                    set: { id in
                        if id != session.dimensionID, let dimension = session.dimensions.first(where: { $0.id == id }) {
                            session.chooseShortcut(dimension.storage)
                        }
                    }), values: session.dimensions.map(\.id), label: { id in session.dimensions.first(where: { $0.id == id })?.name ?? id }, prominent: true
            )
            .frame(maxWidth: maximumWidth).fixedSize()
            .disabled(!session.canChangeEditorMode)
            .hoverHint(
                "Dimension · \(session.dimensions.first(where: { $0.id == session.dimensionID })?.name ?? session.dimensionID)\nSwitch between the world's available dimensions. Pending changes are reviewed before leaving."
            )
        }
    }

    private var detailControls: some View {
        HStack(spacing: Appearance.grid) {
            PixelActionGroup { viewControls }.fixedSize()
            WorkspaceDocumentContext(session: session, editing: editing, showsReturn: false, compact: true)
            PerformanceMonitor(session: session, compact: true)
        }
    }

    @ViewBuilder private var returnControl: some View {
        if session.isWorkshop || editing.isolation != nil && !session.isLocalWorkspace {
            let title = session.returnDocumentTitle
            IconActionButton("arrow.left", title: title, detail: session.returnDocumentDetail) { session.showWorld() }
        }
    }

    @ViewBuilder private var viewControls: some View {
        if !session.isLocalWorkspace { SceneLightingControls(session: session) }
        SceneModeControls(session: session).controls
    }

}

struct WorkspaceRoomControls: View {
    @Bindable var session: DocumentSession

    var body: some View {
        PixelActionGroup(columns: 2) {
            IconActionButton(
                "cube.transparent", title: "Isolate",
                detail: "Open your independent room. Start empty, build, paste or import a structure. Returning keeps the room's work, camera and selection.",
                selected: session.isIsolatedWorkspace && !session.workshop.isJigsawRoom, disabledReason: session.isolateWorkspaceUnavailable
            ) { session.showIsolate() }
            IconActionButton(
                "puzzlepiece.extension", title: "Jigsaw",
                detail: "Assemble a building from structure parts, pools and generation rules. Returning keeps this room's work.",
                enabled: session.canChangeEditorMode, selected: session.workshop.isJigsawRoom
            ) { session.showJigsaw() }
        }.fixedSize()
    }
}
