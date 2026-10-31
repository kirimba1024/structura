import PixelUI
import Meshing
import SwiftUI

@MainActor struct WorkspaceMapLayout {
    let surface: CGFloat
    let slice: CGFloat

    init(height: CGFloat) {
        let images = max(3,height)
        surface = min(Appearance.mapWidth,max(1,(images*0.45/Appearance.grid).rounded(.down)*Appearance.grid))
        slice = max(1,(images-surface)/2)
    }
}

struct WorkspaceMaps: View {
    @Bindable var session: DocumentSession
    let height: CGFloat

    var body: some View {
        if session.isIsolatedWorkspace,let editing = session.editing,let projections = editing.roomProjectionSession() {
            IsolateProjectionPanel(projections: projections,height: height,active: session.sidePanelsShown,selected: editing.selectedEntity,select: session.selectMapEntity,
                animationAction: AnyView(IsolateAnimationControls(session: session,editing: editing)))
        } else if !session.isIsolatedWorkspace {
            let layout = WorkspaceMapLayout(height: height)
            VStack(spacing: 0) {
                MapPanel(session: session,height: layout.surface)
                ForEach(session.maps.crossSections,id: \.projection) { plane in
                    MapCrossSection(session: session,plane: plane,imageHeight: layout.slice)
                }
            }.frame(width: Appearance.panelWidth,height: height,alignment: .top).background(Appearance.paper)
                .overlay(alignment: .leading) { Rectangle().fill(Appearance.muted).frame(width: 1) }
        }
    }
}
