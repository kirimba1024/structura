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
                if !session.isLocalWorkspace,editing.structure == nil,!session.dimensions.isEmpty {
                    PixelPicker(title: "Dimension",selection: Binding(get: { session.dimensionID },set: { id in
                        if id != session.dimensionID,let dimension = session.dimensions.first(where: { $0.id == id }) { session.chooseShortcut(dimension.storage) }
                    }),values: session.dimensions.map(\.id),label: { id in session.dimensions.first(where: { $0.id == id })?.name ?? id })
                        .disabled(!session.canChangeEditorMode)
                        .hoverHint("Dimension\nSwitch between the world's available dimensions. Pending changes are reviewed before leaving.")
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
