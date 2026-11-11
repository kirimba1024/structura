import Meshing
import PixelUI
import SwiftUI

@MainActor struct WorkspaceMapLayout {
    let surface: CGFloat
    let slice: CGFloat

    init(height: CGFloat, width: CGFloat = Appearance.mapWidth) {
        let images = max(3, height)
        surface = min(width, max(1, (images * 0.45 / Appearance.grid).rounded(.down) * Appearance.grid))
        slice = max(1, (images - surface) / 2)
    }
}

struct WorkspaceMaps: View {
    @Bindable var session: DocumentSession
    let height: CGFloat
    var width: CGFloat = Appearance.panelWidth
    var active = true

    var body: some View {
        if session.isIsolatedWorkspace, let editing = session.editing, let projections = editing.roomProjectionSession() {
            IsolateProjectionPanel(
                projections: projections, height: height, width: width, active: active && session.sidePanelsShown)
        } else if !session.isIsolatedWorkspace {
            let layout = WorkspaceMapLayout(height: height, width: width)
            VStack(spacing: 0) {
                MapPanel(session: session, height: layout.surface, width: width)
                ForEach(session.maps.crossSections, id: \.projection) { plane in
                    MapCrossSection(session: session, plane: plane, imageHeight: layout.slice, width: width)
                }
            }.frame(width: width, height: height, alignment: .top).background(Appearance.paper)
                .overlay(alignment: .leading) { Rectangle().fill(Appearance.muted).frame(width: 1) }
        }
    }
}
