import Editing
import Document
import DataUI
import PixelUI
import WorldModel
import SwiftUI

struct WorkspaceToolbar: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Appearance.grid) {
                returnControl
                ActionBar(session: session)
                locationControls(maximumDimensionWidth: 240)
                LoadingStatusBar(session: session,compact: true)
                IssuesButton(log: session.issues) { session.sheet = .issues }
                PixelActionGroup { viewControls }.fixedSize()
                WorkspaceDocumentContext(session: session,editing: editing,showsReturn: false,compact: true)
                PerformanceMonitor(session: session,compact: true)
            }.fixedSize()
            HStack(spacing: Appearance.grid) {
                returnControl
                ActionBar(session: session)
                locationControls(maximumDimensionWidth: 160)
                LoadingStatusBar(session: session,compact: true)
                IssuesButton(log: session.issues) { session.sheet = .issues }
                WorkspaceToolbarMore { overflowControls }
            }.fixedSize()
            HStack(spacing: Appearance.grid) {
                returnControl
                ActionBar(session: session)
                WorkspaceRoomControls(session: session)
                IssuesButton(log: session.issues) { session.sheet = .issues }
                WorkspaceToolbarMore {
                    overflowControls
                    dimensionControl(maximumWidth: 240)
                    LoadingStatusBar(session: session,compact: true)
                }
            }.fixedSize()
            HStack(spacing: Appearance.grid) {
                returnControl
                ActionBar(session: session)
                IssuesButton(log: session.issues) { session.sheet = .issues }
                WorkspaceToolbarMore {
                    WorkspaceRoomControls(session: session)
                    overflowControls
                    dimensionControl(maximumWidth: 240)
                    LoadingStatusBar(session: session,compact: true)
                }
            }.fixedSize()
        }.frame(height: Appearance.controlHeight+Appearance.grid*2)
            .frame(maxWidth: .infinity,alignment: .leading)
            .font(Appearance.note).environment(\.pixelOverlayControls,true)
    }

    private func locationControls(maximumDimensionWidth: CGFloat) -> some View {
        HStack(spacing: Appearance.grid) {
            dimensionControl(maximumWidth: maximumDimensionWidth)
            WorkspaceRoomControls(session: session)
        }.fixedSize()
    }

    @ViewBuilder private func dimensionControl(maximumWidth: CGFloat) -> some View {
        if !session.isLocalWorkspace,editing.structure == nil,!session.dimensions.isEmpty {
            PixelPicker(title: "Dimension",selection: Binding(get: { session.dimensionID },set: { id in
                if id != session.dimensionID,let dimension = session.dimensions.first(where: { $0.id == id }) { session.chooseShortcut(dimension.storage) }
            }),values: session.dimensions.map(\.id),label: { id in session.dimensions.first(where: { $0.id == id })?.name ?? id },prominent: true)
                .frame(maxWidth: maximumWidth).fixedSize()
                .disabled(!session.canChangeEditorMode)
                .hoverHint("Dimension · \(session.dimensions.first(where: { $0.id == session.dimensionID })?.name ?? session.dimensionID)\nSwitch between the world's available dimensions. Pending changes are reviewed before leaving.")
        }
    }

    private var overflowControls: some View {
        HStack(spacing: Appearance.grid) {
            PixelActionGroup { viewControls }.fixedSize()
            WorkspaceDocumentContext(session: session,editing: editing,showsReturn: false,compact: true)
            PerformanceMonitor(session: session,compact: true)
        }
    }

    @ViewBuilder private var returnControl: some View {
        if session.isWorkshop || editing.isolation != nil && !session.isLocalWorkspace {
            let title = session.returnDocumentTitle
            IconActionButton("arrow.left",title: title,detail: session.returnDocumentDetail) { session.showWorld() }
        }
    }

    @ViewBuilder private var viewControls: some View {
        if !session.isLocalWorkspace { SceneLightingControls(session: session) }
        SceneModeControls(session: session).controls
    }

}

private struct WorkspaceToolbarMore<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @State private var shown = false

    var body: some View {
        IconActionButton("ellipsis",title: "More workspace controls",detail: "Lighting, document details, performance and controls that do not fit in this row.") {
            shown.toggle()
        }.hintPopover(isPresented: $shown) {
            VStack(alignment: .leading,spacing: Appearance.grid*2) { content() }
                .font(Appearance.note).padding(8).frame(width: Appearance.panelWidth)
                .foregroundStyle(Appearance.ink).background(Appearance.paper)
        }
    }
}

struct WorkspaceRoomControls: View {
    @Bindable var session: DocumentSession

    var body: some View {
        PixelActionGroup(columns: 2) {
            IconActionButton("cube.transparent",title: "Isolate",detail: "Open your independent room. Start empty, build, paste or import a structure. Returning keeps the room's work, camera and selection.",selected: session.isIsolatedWorkspace && !session.workshop.isJigsawRoom,disabledReason: session.isolateWorkspaceUnavailable) { session.showIsolate() }
            IconActionButton("puzzlepiece.extension",title: "Jigsaw",detail: "Assemble a building from structure parts, pools and generation rules. Returning keeps this room's work.",enabled: session.canChangeEditorMode,selected: session.workshop.isJigsawRoom) { session.showJigsaw() }
        }.fixedSize()
    }
}
