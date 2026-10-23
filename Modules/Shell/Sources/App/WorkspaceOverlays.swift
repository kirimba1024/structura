import Editing
import Document
import Maps
import DataUI
import PixelUI
import Voxel
import Meshing
import MapsCore
import SwiftUI

struct WorkspaceOverlays: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        GeometryReader { geometry in
            let compassSize: CGFloat = 112
            ZStack {
                ViewportHost(session: session)
                if session.lookMode { Crosshair().allowsHitTesting(false) }
                SceneTargetLabels(session: session,editing: editing)
                HStack(spacing: 0) {
                    leftPanel(height: geometry.size.height)
                        .frame(width: Appearance.panelWidth,height: geometry.size.height).clipped().background(Appearance.paper)
                    Spacer(minLength: 0)
                    WorkspaceMaps(session: session,height: geometry.size.height)
                }.opacity(session.sidePanelsShown ? 1 : 0)
                    .allowsHitTesting(session.sidePanelsShown).accessibilityHidden(!session.sidePanelsShown)
                WorkspaceCompass(session: session).frame(width: compassSize,height: compassSize)
                    .frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topTrailing)
                    .padding(.trailing,session.scenePanelWidth+8).padding(.top,8)
                ViewThatFits(in: .horizontal) {
                    sceneControls(compact: false).fixedSize()
                    sceneControls(compact: true).fixedSize()
                }
                    .frame(width: max(1,geometry.size.width-session.scenePanelWidth*2-compassSize-24),alignment: .leading)
                    .frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading)
                    .padding(.leading,session.scenePanelWidth+8).padding(.top,8)
                if let message = session.framingMessage {
                    Text(message).font(Appearance.note).padding(6).background(Appearance.paper)
                        .frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .bottom)
                        .padding(.horizontal,session.scenePanelWidth+8).padding(.bottom,44).allowsHitTesting(false)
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

    private func sceneControls(compact: Bool) -> some View {
        HStack(spacing: 4) {
            if session.isWorkshop && !session.sidePanelsShown || editing.isolation != nil {
                let title = session.returnDocumentTitle
                Button { session.showWorld() } label: {
                    if compact { Image(systemName: "arrow.uturn.backward") }
                    else { Label(title,systemImage: "arrow.uturn.backward") }
                }.font(Appearance.note).frame(width: compact ? Appearance.controlHeight : nil)
                    .accessibilityLabel(title)
                    .hoverHint(title+"\n"+session.returnDocumentDetail)
            }
            SceneLightingControls(session: session)
            SceneModeControls(session: session)
        }
    }

    @ViewBuilder private func leftPanel(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            WorkspaceDocumentContext(session: session,editing: editing)
            panelContents(height: max(1,height-WorkspaceDocumentContext.height))
        }
    }

    @ViewBuilder private func panelContents(height: CGFloat) -> some View {
        if let context = session.dataEditor {
            VStack(spacing: 0) {
                HStack {
                    IconActionButton("arrow.left",title: "Back to scene · Esc",detail: "Close the data editor. Pending input stays with its object; accepted edits stay in the document.") { session.closeDataEditor() }.frame(width: 28)
                    Spacer(minLength: 0)
                }.padding(.horizontal,8).frame(height: 36)
                DataWorkspace(session: session,editing: editing,players: session.players,context: context,embedded: true).id(context.id)
            }
        } else if let section = session.toolWorkspace {
            ToolWorkspace(session: session,editing: editing,section: section)
        } else {
            WorkspaceInspector(session: session,editing: editing,height: height,showsDocumentContext: false)
        }
    }



}

struct WorkspaceDock: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @State private var coordinatesShown = false
    @State private var selectionShown = false

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 6) {
                ActionBar(editing: editing,session: session,compact: true)
                Divider().frame(height: 18)
                Button { coordinatesShown.toggle() } label: { Image(systemName: "location") }.frame(width: 28).hoverHint("Camera coordinates\nShow the camera's X, Y and Z position. Moving the camera does not move the selection.")
                    .accessibilityLabel("Camera coordinates").hintPopover(isPresented: $coordinatesShown,arrowEdge: .top) {
                        PositionCoordinates(position: session.camera.position).font(Appearance.note).padding(12).background(Appearance.paper)
                    }
                Button { selectionShown.toggle() } label: { Image(systemName: "cube.transparent") }.frame(width: 28).hoverHint("Selection details\n"+editing.selectionSummary+". Show its coordinates and the controls for the current mode.")
                    .accessibilityLabel("Selection details").hintPopover(isPresented: $selectionShown,arrowEdge: .top) {
                        VStack(alignment: .leading,spacing: 8) { Text(session.selectionIdentity?.help ?? "No selected object"); Text(editing.selectionSummary); Text(hoverHint); Text(inputHint) }
                            .font(Appearance.note).padding(12).frame(width: 304).background(Appearance.paper)
                    }
                WorkspaceDraftMenu(session: session)
                Text(statusText).lineLimit(1).truncationMode(.tail)
                    .frame(minWidth: 0,maxWidth: .infinity,alignment: .leading).layoutPriority(-1).hoverHint(statusText+"\n"+inputHint)
                LoadingStatusBar(session: session)
                PerformanceMonitor(session: session)
                IssuesButton(log: session.issues,compact: true) { session.sheet = .issues }
            }.font(Appearance.note).padding(.horizontal,6).frame(width: geometry.size.width,height: Appearance.dockHeight)
        }.frame(height: Appearance.dockHeight).background(Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }

    var statusText: String {
        if editing.preview != nil,let reason = EditorCommand.apply.disabledReason(in: session) { return "Cannot apply: "+reason }
        if let message = editing.saveNotice ?? editing.statusModel.actionError ?? editing.statusModel.savedMessage { return message }
        if let section = session.toolWorkspace { return section.rawValue }
        if session.dataEditor != nil { return session.selectionIdentity?.title ?? "Data" }
        if editing.preview != nil { return editing.previewDetail }
        if editing.isStamping { return editing.placementName }
        if session.selectedPointerTool == .paint {
            return session.paletteTab == .blocks ? ObjectNames.display(editing.materialModel.blockIdentifier) : session.paletteTab.rawValue
        }
        return editing.selectionSummary
    }

    private var inputHint: String {
        if session.input.prefersLook { return "Fly · WASD: move · E/Q: up/down · Tab: edit" }
        if let prompt = session.palettePrompt { return prompt+" from the palette" }
        if editing.isStamping {
            return editing.brushModel.applyImmediately ? "Click to place a copy · ⌘Z: undo" : "Click to preview a copy · Apply to place"
        }
        if let preview = editing.preview {
            if preview.isPlacement,editing.placement.followsCursor {
                return editing.brushModel.applyImmediately ? "Click to place · Esc: cancel" : "Click to fix placement · Apply to accept"
            }
            return "Preview · Apply to accept · Esc: cancel"
        }
        switch session.selectedPointerTool ?? .select {
        case .select: return "Edit · Click to select · Shift-click to extend"
        case .paint:
            let action = editing.brushAction
            return editing.brushModel.applyImmediately ? "Click or drag to \(action) · ⌘Z: undo" : "Click or drag to preview · Apply to \(action)"
        case .erase: return editing.brushModel.applyImmediately ? "Edit · Click or drag to erase · ⌘Z: undo" : "Edit · Click to preview · Apply to erase"
        }
    }

    private var hoverHint: String {
        if let prompt = session.palettePrompt { return prompt+" from the palette" }
        if session.cursorMode,session.selectedPointerTool == .paint,!editing.usesTerrainBrush,let point = session.hoverBlock {
            return "\(editing.brushModel.placeBlocks ? "Place" : "Replace with") \(ObjectNames.display(editing.materialModel.blockIdentifier)) · \(point.x), \(point.y), \(point.z)"
        }
        return session.cursorMode && !session.hoverLabel.isEmpty ? session.hoverLabel : inputHint
    }
}

struct SceneModeControls: View {
    @Bindable var session: DocumentSession
    var body: some View {
        HStack(spacing: 4) {
            IconActionButton("cursorarrow",title: "Cursor · Tab",detail: "Release the pointer to select objects and use the interface. Right-drag looks around; Tab returns to flight.",selected: !session.input.prefersLook) { session.chooseSceneLook(false) }.frame(width: 28)
            IconActionButton("airplane",title: "Fly · Tab",detail: "Look around with the mouse. WASD moves; E and Q move up and down. Tab releases the pointer for editing.",selected: session.input.prefersLook) { session.chooseSceneLook(true) }.frame(width: 28)
            IconActionButton("sidebar.left",title: session.sidePanelsShown ? "Hide side panels · ⌘\\" : "Show side panels · ⌘\\",detail: "Use the full scene width, or restore the inspector and maps. The camera and pending input stay in place.",selected: !session.sidePanelsShown) { session.toggleSidePanels() }.frame(width: 28)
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
                    .toggleStyle(.checkbox).hoverHint("Show the first surface from this coordinate toward \(direction == .north ? "+Z" : "−X"). Turn off for a one-block slice.")
                Spacer(minLength: 0)
                Text("Zoom").foregroundStyle(Appearance.secondaryInk)
                Button("−") { session.maps.zoomCrossSection(direction,factor: 0.5) }.frame(width: 24)
                    .hoverHint("Zoom out").accessibilityLabel("Zoom out")
                Button("+") { session.maps.zoomCrossSection(direction,factor: 2) }.frame(width: 24)
                    .hoverHint("Zoom in").accessibilityLabel("Zoom in")
            }.font(Appearance.note).padding(.horizontal,4).frame(height: Self.headerHeight)
            MapCanvas(session: session,frame: plane.frame,image: plane.image,projection: plane.projection)
                .frame(height: imageHeight)
        }.frame(width: Appearance.mapWidth).background(Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }
}
