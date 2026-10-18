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
            HStack(spacing: 0) {
                if let context = session.dataEditor {
                    VStack(spacing: 0) {
                        HStack { Button("Back") { session.closeDataEditor() }; Text(context.title).lineLimit(1); Spacer(minLength: 0) }.padding(8)
                        DataWorkspace(session: session,editing: editing,players: session.players,context: context,embedded: true).id(context.id)
                    }.frame(width: min(640,max(Appearance.panelWidth,geometry.size.width-Appearance.panelWidth-320))).background(Appearance.paper)
                } else if let section = session.toolWorkspace {
                    ToolWorkspace(session: session,editing: editing,section: section)
                        .frame(width: section == .individual && session.individual.editorShown ? min(640,max(Appearance.panelWidth,geometry.size.width-Appearance.panelWidth-320)) : Appearance.panelWidth)
                } else {
                    WorkspaceInspector(session: session, editing: editing, height: geometry.size.height)
                        .frame(width: Appearance.panelWidth).background(Appearance.paper)
                }

                ZStack(alignment: .topTrailing) {
                    ViewportHost(session: session)
                    if session.dataEditor == nil {
                        if session.lookMode { Crosshair().allowsHitTesting(false) }
                        WorkspaceCompass(session: session).frame(width: 128, height: 128).padding(8)
                        SceneLightingControls(session: session).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(8)
                        SceneTargetLabels(session: session, editing: editing)
                        if editing.isolation != nil {
                            Button("Show world") { session.isolateSelection() }.frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .bottomLeading).padding(8)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                WorkspaceMaps(session: session, height: geometry.size.height)
            }
        }
        .onChange(of: editing.selectionRequest, initial: true) { _, request in
            editing.projections.shown = request != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil
        }
        .onChange(of: editing.virtualStructure?.id) { _,_ in
            editing.projections.shown = editing.selectionRequest != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil
        }
        .onChange(of: session.scenePlayer.selected?.id) { _,_ in
            editing.projections.shown = editing.selectionRequest != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil
        }
        .onChange(of: editing.placement.isStamping,initial: true) { _,stamping in
            if stamping { session.showPlacementInScene() }
        }
        .onChange(of: editing.preview?.isPlacement) { _,placing in
            if placing == true { session.showPlacementInScene() }
        }
    }


}

struct WorkspaceDock: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        HStack(alignment: .top,spacing: 0) {
            ActionBar(editing: editing,session: session).padding(.horizontal,8).padding(.vertical,4).frame(width: Appearance.panelWidth)
                .overlay(alignment: .trailing) { Rectangle().fill(Appearance.muted).frame(width: 1) }
            VStack(alignment: .leading,spacing: 4) {
                HStack(spacing: 12) {
                    PositionCoordinates(position: session.camera.position)
                        .help(String(format: "Speed %.0f · WASD: move · E/Q: up/down · Shift: faster", session.camera.speed))
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        Button("Edit") { session.chooseSceneLook(false) }
                            .buttonStyle(PixelButtonStyle(selected: !session.input.prefersLook))
                            .help("Use the pointer to select objects and build · Tab")
                            .accessibilityValue(session.input.prefersLook ? "" : "Selected")
                        Button("Fly") { session.chooseSceneLook(true) }
                            .buttonStyle(PixelButtonStyle(selected: session.input.prefersLook))
                            .help("Look around and move with WASD · E/Q: up/down · Tab")
                            .accessibilityValue(session.input.prefersLook ? "Selected" : "")
                    }.font(Appearance.note).disabled(!session.acceptsSceneInput)
                }.frame(height: 28)
                HStack(spacing: 4) {
                    VStack(alignment: .leading,spacing: 0) {
                        Text(hoverHint)
                            .lineLimit(1).help(session.hoverLabel.isEmpty ? inputHint : session.hoverLabel)
                        Text(editing.selectionSummary).lineLimit(1)
                    }.frame(maxWidth: .infinity,alignment: .leading).font(Appearance.note)
                    Button("Clear") { editing.clear() }.disabled(editing.selection == nil && editing.virtualStructure == nil || editing.busy)
                }.frame(height: 28)
            }.padding(.horizontal,8).padding(.vertical,4).frame(maxWidth: .infinity,alignment: .leading)
        }.font(Appearance.body).frame(height: Appearance.dockHeight).background(Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }

    private var inputHint: String {
        if session.input.prefersLook { return "Fly · WASD: move · E/Q: up/down · Tab: edit" }
        if editing.isStamping { return "Edit · Click to place · Esc to cancel" }
        switch editing.brushModel.pointerTool {
        case .select: return "Edit · Click to select · Shift-click to extend"
        case .paint: return editing.brushModel.applyImmediately ? "Edit · Click or drag to build · ⌘Z: undo" : "Edit · Click to preview · Apply to build"
        case .erase: return editing.brushModel.applyImmediately ? "Edit · Click or drag to erase · ⌘Z: undo" : "Edit · Click to preview · Apply to erase"
        }
    }

    private var hoverHint: String {
        if session.cursorMode,editing.brushModel.pointerTool == .paint,!editing.usesTerrainBrush,let point = session.hoverBlock {
            return "\(editing.brushModel.placeBlocks ? "Place" : "Replace with") \(ObjectNames.display(editing.materialModel.blockIdentifier)) · \(point.x), \(point.y), \(point.z)"
        }
        return session.cursorMode && !session.hoverLabel.isEmpty ? session.hoverLabel : inputHint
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
                    .toggleStyle(.checkbox).help("Show the first surface from this coordinate toward \(direction == .north ? "+Z" : "−X"). Turn off for a one-block slice.")
                Spacer(minLength: 0)
                Text("Zoom").foregroundStyle(Appearance.muted)
                Button("−") { session.maps.zoomCrossSection(direction,factor: 0.5) }.frame(width: 24)
                    .help("Zoom out").accessibilityLabel("Zoom out")
                Button("+") { session.maps.zoomCrossSection(direction,factor: 2) }.frame(width: 24)
                    .help("Zoom in").accessibilityLabel("Zoom in")
            }.font(Appearance.note).padding(.horizontal,4).frame(height: Self.headerHeight)
            MapCanvas(session: session,frame: plane.frame,image: plane.image,projection: plane.projection)
                .frame(height: imageHeight)
        }.frame(width: Appearance.mapWidth).background(Appearance.paper)
            .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }
}
