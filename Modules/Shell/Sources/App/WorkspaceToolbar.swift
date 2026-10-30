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
        VStack(alignment: .leading,spacing: 4) {
            PixelActionLayout {
                sceneControls
                ActionBar(session: session)
                HStack(spacing: Appearance.grid) {
                    if !session.isLocalWorkspace,editing.structure == nil,!session.dimensions.isEmpty {
                        PixelPicker(title: "Dimension",selection: Binding(get: { session.dimensionID },set: { id in
                            if id != session.dimensionID,let dimension = session.dimensions.first(where: { $0.id == id }) { session.chooseShortcut(dimension.storage) }
                        }),values: session.dimensions.map(\.id),label: { id in session.dimensions.first(where: { $0.id == id })?.name ?? id })
                            .disabled(!session.canChangeEditorMode)
                            .hoverHint("Dimension\nSwitch between the world's available dimensions. Pending changes are reviewed before leaving.")
                    }
                    WorkspaceRoomControls(session: session)
                }
                LoadingStatusBar(session: session)
                PerformanceMonitor(session: session)
                IssuesButton(log: session.issues) { session.sheet = .issues }
            }
        }.font(Appearance.note).environment(\.pixelOverlayControls,true)
    }

    private var sceneControls: some View {
        PixelActionGroup {
            if session.isWorkshop && !session.sidePanelsShown || editing.isolation != nil && !session.isLocalWorkspace {
                let title = session.returnDocumentTitle
                IconActionButton("arrow.uturn.backward",title: title,detail: session.returnDocumentDetail) { session.showWorld() }
            }
            if !session.isLocalWorkspace { SceneLightingControls(session: session) }
            SceneModeControls(session: session).controls
        }
    }

}

struct WorkspaceRoomControls: View {
    @Bindable var session: DocumentSession

    var body: some View {
        PixelActionGroup {
            IconActionButton("cube.transparent",title: "Isolate",detail: "Open your independent room. Start empty, build, paste or import a structure. Returning keeps the room's work, camera and selection.",selected: session.isIsolatedWorkspace && !session.workshop.isJigsawRoom,disabledReason: session.isolateWorkspaceUnavailable) { session.showIsolate() }
            IconActionButton("puzzlepiece.extension",title: "Jigsaw",detail: "Assemble a building from structure parts, pools and generation rules. Returning keeps this room's work.",enabled: session.canChangeEditorMode,selected: session.workshop.isJigsawRoom) { session.showJigsaw() }
        }
    }
}
