import Editing
import Document
import Maps
import DataUI
import PixelUI
import Voxel
import Meshing
import MapsCore
import SwiftUI

extension DocumentSession {
    var sceneRightPanelWidth: CGFloat { scenePanelWidth }
}

struct WorkspaceOverlays: View {
    static let compassSize: CGFloat = 112
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        GeometryReader { geometry in
            let compassSize = Self.compassSize
            ZStack {
                ViewportHost(session: session)
                if session.lookMode,!session.isLocalWorkspace { Crosshair().allowsHitTesting(false) }
                SceneTargetLabels(session: session,editing: editing)
                JigsawConnectorOverlay(session: session,editing: editing)
                HStack(alignment: .top,spacing: 0) {
                    leftPanel(height: geometry.size.height)
                        .frame(width: Appearance.panelWidth,height: geometry.size.height,alignment: .top).clipped().background(Appearance.paper)
                    Spacer(minLength: 0)
                    if session.editsJigsawPart,session.application.jigsaw.shown {
                        JigsawGraphPanel(session: session).frame(width: Appearance.panelWidth,height: geometry.size.height)
                    } else { WorkspaceMaps(session: session,height: geometry.size.height) }
                }.opacity(session.sidePanelsShown ? 1 : 0)
                    .hoverHintsEnabled(session.sidePanelsShown && !session.maps.shown)
                    .allowsHitTesting(session.sidePanelsShown).accessibilityHidden(!session.sidePanelsShown)
                VStack(alignment: .trailing,spacing: 4) {
                    WorkspaceCompass(session: session).frame(width: compassSize,height: compassSize)
                    CameraCoordinates(session: session).frame(width: min(240,max(compassSize,geometry.size.width-session.scenePanelWidth-session.sceneRightPanelWidth-16)))
                }
                    .frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topTrailing)
                    .padding(.trailing,session.sceneRightPanelWidth+8).padding(.top,8)
                WorkspaceToolbar(session: session,editing: editing)
                    .frame(width: max(1,geometry.size.width-session.scenePanelWidth-session.sceneRightPanelWidth-compassSize-24),alignment: .leading)
                    .fixedSize(horizontal: false,vertical: true)
                    .frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading)
                    .padding(.leading,session.scenePanelWidth+8).padding(.top,8)
                if let message = session.framingMessage {
                    Text(message).font(Appearance.note).padding(6).background(Appearance.paper)
                        .frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .bottom)
                        .padding(.leading,session.scenePanelWidth+8).padding(.trailing,session.sceneRightPanelWidth+8).padding(.bottom,44).allowsHitTesting(false)
                }
            }.clipped()

        }
        .onChange(of: editing.selectionRequest, initial: true) { _,_ in updateProjectionVisibility() }
        .onChange(of: editing.virtualStructure?.id) { _,_ in updateProjectionVisibility() }
        .onChange(of: session.scenePlayer.selected?.id) { _,_ in updateProjectionVisibility() }
        .onChange(of: session.sidePanelsShown) { _,_ in updateProjectionVisibility() }
    }

    private func updateProjectionVisibility() {
        editing.projections.shown = session.sidePanelsShown && (editing.selectionRequest != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil)
    }

    @ViewBuilder private func leftPanel(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            WorkspaceDocumentContext(session: session,editing: editing)
            panelContents(height: max(1,height-WorkspaceDocumentContext.height))
            if session.toolWorkspace?.usesCompactPanel == true { Spacer(minLength: 0) }
        }
    }

    @ViewBuilder private func panelContents(height: CGFloat) -> some View {
        if let context = session.dataEditor {
            VStack(spacing: 0) {
                PixelActionGroup {
                    IconActionButton("arrow.left",title: "Back to scene · Esc",detail: "Close the data editor. Pending input stays with its object; accepted edits stay in the document.") { session.closeDataEditor() }.frame(width: 28)
                }.padding(.horizontal,8).frame(height: 36)
                DataWorkspace(session: session,editing: editing,players: session.players,context: context).id(context.id)
            }
        } else if let section = session.toolWorkspace {
            ToolWorkspace(session: session,editing: editing,section: section,maximumHeight: max(1,height-ToolWorkspace.headerHeight(for: section)-1))
        } else {
            WorkspaceInspector(session: session,editing: editing,height: height,showsDocumentContext: false)
        }
    }



}


struct SceneModeControls: View {
    @Bindable var session: DocumentSession
    var body: some View { PixelActionGroup { controls } }
    @ViewBuilder var controls: some View {
        Group {
            if !session.isLocalWorkspace {
                IconActionButton("cursorarrow",title: "Cursor · Tab",detail: "Release the pointer to select objects and use the interface. Right-drag looks around; Tab returns to flight.",selected: !session.input.prefersLook) { session.chooseSceneLook(false) }.frame(width: 28)
                IconActionButton("airplane",title: "Fly · Tab",detail: "Look around with the mouse. WASD moves; E and Q move up and down. Tab releases the pointer for editing.",selected: session.input.prefersLook) { session.chooseSceneLook(true) }.frame(width: 28)
            }
            IconActionButton("sidebar.left",title: session.sidePanelsShown ? "Hide side panels · ⌘\\" : "Show side panels · ⌘\\",detail: session.isLocalWorkspace ? "Use the full room width, or restore the local inspector. The camera and pending input stay in place." : "Use the full scene width, or restore the inspector and maps. The camera and pending input stay in place.",selected: !session.sidePanelsShown) { session.toggleSidePanels() }.frame(width: 28)
        }
    }
}

struct MapCrossSection: View {
    static let headerHeight: CGFloat = 32
    static let imageHeight = Appearance.mapWidth/2
    static var height: CGFloat { headerHeight+imageHeight }
    @Bindable var session: DocumentSession
    @ObservedObject var plane: MapPlaneSession
    var imageHeight: CGFloat = Self.imageHeight

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                let direction = plane.projection
                let current = Int(floor(session.camera.position[direction.depthAxis]))
                let coordinate = plane.frame?.geometry?.plane ?? current
                Text("\(direction == .north ? "XY · Z" : "ZY · X") \(coordinate)").monospacedDigit()
                Toggle("Projection",isOn: Binding(get: { plane.projects },set: { session.maps.projectCrossSection(direction,enabled: $0) }))
                    .toggleStyle(PixelToggleStyle()).hoverHint("Show the first surface from this coordinate toward \(direction == .north ? "+Z" : "−X"). Turn off for a one-block slice.")
                Spacer(minLength: 0)
                Text("Zoom").foregroundStyle(Appearance.secondaryInk)
                IconActionButton("minus.magnifyingglass",title: "Zoom map out",detail: "Show a wider area in this cross-section. Camera and document contents stay unchanged.") { session.maps.zoomCrossSection(direction,factor: 0.5) }
                IconActionButton("plus.magnifyingglass",title: "Zoom map in",detail: "Show more detail in this cross-section. Camera and document contents stay unchanged.") { session.maps.zoomCrossSection(direction,factor: 2) }
            }.font(Appearance.note).padding(.horizontal,4).frame(height: Self.headerHeight)
            MapCanvas(session: session,frame: plane.frame,image: plane.image,projection: plane.projection)
                .frame(height: imageHeight)
        }.frame(width: Appearance.mapWidth).background(Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }
}
