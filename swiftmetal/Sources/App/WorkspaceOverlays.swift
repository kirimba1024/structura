import SwiftUI

struct WorkspaceOverlays: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var editing: EditingSession

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                WorkspaceInspector(session: session,editing: editing,height: geometry.size.height)
                    .frame(width: Appearance.panelWidth).background(Appearance.paper)

                ZStack(alignment: .topTrailing) {
                    ViewportHost(session: session)
                    if session.lookMode { Crosshair().allowsHitTesting(false) }
                    TimelineView(.animation(minimumInterval: 1.0/60)) { _ in
                        AxisCompass(camera: session.camera)
                    }.frame(width: 128,height: 128).padding(8).allowsHitTesting(false)
                    SceneTargetLabels(session: session,editing: editing)
                }.frame(maxWidth: .infinity,maxHeight: .infinity).clipped()
                WorkspaceMaps(session: session,height: geometry.size.height)
            }
        }
        .onChange(of: editing.selectionRequest,initial: true) { _,request in
            if request == nil { session.previewShown = false; session.toolsShown = true }
            editing.projections.shown = request != nil || editing.virtualStructure != nil
        }
        .onChange(of: editing.virtualStructure?.id) { _,_ in
            editing.projections.shown = editing.selectionRequest != nil || editing.virtualStructure != nil
        }
        .onChange(of: editing.selectionFocusTicket) { _,_ in
            session.previewShown = true; session.toolsShown = false
        }
        .onAppear {
            if editing.selection != nil { session.previewShown = true; session.toolsShown = false }
        }
        .onChange(of: editing.preview?.isPlacement) { _,placing in
            if placing == true { session.previewShown = true; session.toolsShown = false; session.startSelecting() }
        }
    }


}

struct WorkspaceDock: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var editing: EditingSession

    var body: some View {
        HStack(alignment: .top,spacing: 0) {
            ActionBar(editing: editing).padding(.horizontal,8).padding(.vertical,4).frame(width: Appearance.panelWidth)
                .overlay(alignment: .trailing) { Rectangle().fill(Appearance.muted).frame(width: 1) }
            VStack(alignment: .leading,spacing: 4) {
                HStack(spacing: 12) {
                    PositionCoordinates(position: session.camera.position)
                    Spacer(minLength: 0)
                }.frame(height: 20).help(String(format: "Speed %.0f · WASD: move · E/Q: up/down · Shift: faster · Tab: cursor",session.camera.speed))
                HStack(spacing: 4) {
                    VStack(alignment: .leading,spacing: 0) {
                        Text(session.cursorMode ? session.hoverLabel.isEmpty ? "Point at a block or entity" : session.hoverLabel : "Free look · Tab: cursor · Shift: faster")
                            .lineLimit(1).help(session.hoverLabel)
                        Text(editing.selectionSummary).lineLimit(1)
                    }.frame(maxWidth: .infinity,alignment: .leading).font(Appearance.note)
                    Button("Clear") { editing.clear() }.disabled(editing.selection == nil && editing.virtualStructure == nil || editing.busy)
                }.frame(height: 32)
            }.padding(.horizontal,8).padding(.vertical,4).frame(maxWidth: .infinity,alignment: .leading)
        }.font(Appearance.body).frame(height: Appearance.dockHeight).background(Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }
}

struct MapCrossSection: View {
    static let headerHeight: CGFloat = 32
    static let imageHeight = Appearance.mapWidth/2
    static var height: CGFloat { headerHeight+imageHeight }
    @ObservedObject var session: EditorSession
    @ObservedObject var plane: MapPlaneSession
    var imageHeight: CGFloat = Self.imageHeight

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                let direction = plane.projection
                let current = Int(floor(session.camera.position[direction.depthAxis]))
                let coordinate = plane.projects ? current : plane.frame?.geometry?.plane ?? current
                Text("\(direction == .north ? "XY · Z" : "ZY · X") \(coordinate)").monospacedDigit()
                Toggle("Projection",isOn: Binding(get: { plane.projects },set: { session.maps.projectCrossSection(direction,enabled: $0) }))
                    .toggleStyle(.checkbox).help("Project the loaded terrain within the local 32-chunk radius")
                Spacer(minLength: 0)
                Button("−") { session.maps.zoomCrossSection(direction,factor: 0.5) }.frame(width: 24)
                Button("+") { session.maps.zoomCrossSection(direction,factor: 2) }.frame(width: 24)
            }.font(Appearance.note).padding(.horizontal,4).frame(height: Self.headerHeight)
            MapCanvas(session: session,frame: plane.frame,image: plane.image,projection: plane.projection)
                .frame(height: imageHeight)
        }.frame(width: Appearance.mapWidth).background(Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }
}
