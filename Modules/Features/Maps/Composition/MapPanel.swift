import Maps
import PixelUI
import Meshing
import MapsCore
import SwiftUI

struct MapPanel: View {
    @Bindable var session: DocumentSession
    var height = Appearance.mapWidth
    @State private var expandFrame = CGRect.zero

    var body: some View {
        VStack(spacing: 0) {
            MapCanvas(session: session,frame: session.maps.frame,image: session.maps.image,projection: .top,labelExclusions: [expandFrame])
                .frame(height: height)
                .overlay(alignment: .topTrailing) {
                    PixelActionGroup {
                        IconActionButton("arrow.up.left.and.arrow.down.right",title: "Expand map · M",detail: "Open this document's map with its view and zoom. M or Esc returns to the scene.") { session.toggleMap() }
                        IconActionButton("globe",title: "World atlas",detail: "Open an independent overview of this dimension's saved terrain, beyond the local map radius.",disabledReason: session.atlasDisabledReason) { session.openAtlas() }
                    }.padding(4)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("minimap")) } action: { expandFrame = $0 }
                }
                .coordinateSpace(name: "minimap")
        }.frame(width: Appearance.mapWidth).background(Appearance.paper)
            .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted).frame(height: 1) }
            .overlay(alignment: .bottomLeading) {
                if let message = session.maps.pointFailure {
                    Text(message).font(Appearance.note).lineLimit(3).padding(6).background(Appearance.paper)
                        .hoverHint(message).allowsHitTesting(false)
                }
            }
    }
}

struct MapWorkspace: View {
    @Bindable var session: DocumentSession
    var usesMetal = true
    @State private var statusFrame = CGRect.zero
    @State private var legendFrame = CGRect.zero

    var body: some View {
        VStack(spacing: 0) {
            PixelActionLayout { modes; MapEntityFilterPanel(session: session); navigation }
                .frame(maxWidth: .infinity).buttonStyle(PixelButtonStyle(expands: true)).padding(8)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { planeControls; Spacer(minLength: 0); displayControls }
                    .fixedSize(horizontal: true,vertical: false)
                VStack(alignment: .leading,spacing: 4) {
                    HStack(spacing: 8) { planeControls; Spacer(minLength: 0) }
                    HStack(spacing: 8) { Spacer(minLength: 0); displayControls }
                }
            }.frame(maxWidth: .infinity,alignment: .leading).padding(.horizontal,8).padding(.bottom,8)
            map
                .hoverHint("Map navigation\nDrag to pan. Scroll or pinch to zoom. Double-click to move the camera here. M or Esc returns to 3D.")
                .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted).frame(height: 1) }
            if let editing = session.editing { WorkspaceDocumentContext(session: session,editing: editing) }
        }.font(Appearance.body).background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
    }

    @ViewBuilder private var planeControls: some View {
        if session.maps.mode == .slice || session.maps.mode == .projection {
            PixelPicker(title: "Plane",selection: Binding(get: { session.maps.projection },set: { session.maps.selectProjection($0) }),values: MapProjection.allCases,label: { $0.viewLabel }).frame(width: 156)
            IconActionButton("minus",title: "Previous plane",detail: "Decrease the coordinate by one block in the current projection.") { session.maps.setPlane(session.maps.effectivePlane-1) }
            TextField("Coordinate",value: Binding(get: { session.maps.effectivePlane },set: { session.maps.setPlane($0) }),format: .number.grouping(.never))
                .modifier(PixelTextFieldAppearance(axis: session.maps.projection.depthAxis,title: "Map plane",detail: "Set the block coordinate of this projection. Follow camera returns to the camera's coordinate.")).frame(width: 80)
            IconActionButton("plus",title: "Next plane",detail: "Increase the coordinate by one block in the current projection.") { session.maps.setPlane(session.maps.effectivePlane+1) }
            IconActionButton("location.fill",title: "Follow camera",detail: "Follow the camera coordinate. Side projections start there; Slice shows only that plane.",selected: session.maps.slice == nil,
                disabledReason: session.maps.slice == nil ? "The plane already follows the camera." : nil) { session.maps.setPlane(nil) }
        }
    }

    @ViewBuilder private var displayControls: some View {
        if session.maps.mode == .surface && session.maps.projection.depthAxis == 1 {
            PixelPicker(title: "Color",selection: Binding(get: { session.maps.colorStyle.coloring },set: { session.maps.colorStyle.coloring = $0 }),
                values: MapColoring.allCases,label: { $0.title })
                .frame(width: 200)
        }
        if session.maps.mode == .surface {
            Toggle("Contours",isOn: Binding(get: { session.maps.colorStyle.contours },set: { session.maps.colorStyle.contours = $0 })).toggleStyle(PixelToggleStyle()).font(Appearance.note)
                .disabled(session.maps.projection.depthAxis != 1).hoverHint("Height contours every 8 blocks")
        }
        if session.maps.mode == .isometric {
            IconActionButton("rotate.left",title: "Rotate map left",detail: "Turn the isometric map 90 degrees left. The camera and document stay unchanged.") { session.maps.isometricTurn = (session.maps.isometricTurn+3)%4 }
            IconActionButton("rotate.right",title: "Rotate map right",detail: "Turn the isometric map 90 degrees right. The camera and document stay unchanged.") { session.maps.isometricTurn = (session.maps.isometricTurn+1)%4 }
        }
        Toggle("Grid",isOn: Binding(get: { session.maps.chunkGrid },set: { session.maps.chunkGrid = $0 })).toggleStyle(PixelToggleStyle()).font(Appearance.note)
        if session.maps.mode != .isometric {
            Toggle("Names",isOn: Binding(get: { session.maps.names },set: { session.maps.names = $0 })).toggleStyle(PixelToggleStyle()).font(Appearance.note)
                .hoverHint("Entity names\nShow a short title for every visible marker on the maps. Turn off to hide all entity titles.")
            PixelPicker(title: "Creatures",selection: Binding(get: { session.maps.creatures },set: { session.maps.creatures = $0 }),values: CreatureMarkers.allCases,label: { $0.title }).frame(width: 180)
        }
    }

    private var map: some View {
        Group {
                if session.maps.mode == .isometric { MapIsometricCanvas(session: session) }
                else {
                MapCanvas(session: session,frame: session.maps.contents[session.maps.projection]?.frame,image: session.maps.contents[session.maps.projection]?.image,projection: session.maps.projection,usesMetal: usesMetal,labelExclusions: [statusFrame,legendFrame])
                .overlay(alignment: .topLeading) {
                    let status = session.maps.status(session.maps.projection)
                    Text(status).lineLimit(3).frame(maxWidth: session.maps.pointFailure == nil ? nil : 440,alignment: .leading)
                        .hoverHint(status)
                        .font(Appearance.note).padding(8).background(Appearance.paper).allowsHitTesting(false)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("map workspace")) } action: { statusFrame = $0 }
                }
                .overlay(alignment: .topTrailing) {
                    if session.maps.mode == .surface,session.maps.colorStyle.coloring == .height {
                        HStack(spacing: 4) {
                            let height = session.maps.mapHeightRange
                            Text("Y \(height.minimum)")
                            LinearGradient(colors: (0...3).map { index in
                                let color = MapColorStyle.heightColor(height.minimum+(height.height-1)*index/3,in: height)
                                return Color(red: Double(color.x)/255,green: Double(color.y)/255,blue: Double(color.z)/255)
                            },startPoint: .leading,endPoint: .trailing).frame(width: 64,height: 8)
                            Text("\(height.maximum-1)")
                        }.font(Appearance.note).padding(8).background(Appearance.paper)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("map workspace")) } action: { legendFrame = $0 }
                        .onDisappear { legendFrame = .zero }
                    }
                }
                .coordinateSpace(name: "map workspace")
                }
            }
    }

    private var modes: some View {
        PixelActionGroup {
            IconActionButton("arrow.left",title: "Back to scene · M / Esc",detail: "Return to the 3D editor. The map keeps its position and zoom.") { session.toggleMap() }.frame(width: 28)
            ForEach([MapMode.surface,.slice,.projection,.isometric],id: \.self) { mode in
                IconActionButton(mode == .surface ? "map" : mode == .slice ? "square.3.layers.3d" : mode == .projection ? "rectangle.on.rectangle" : "cube",
                    title: mode.title,
                    detail: mode == .surface ? "Show the top surface of the terrain." : mode == .slice ? "Show exactly one block layer. Choose its plane and coordinate below." : mode == .projection ? "Show the first visible block surface from the chosen plane. Change its coordinate to cut into the terrain." : "Show an angled map. Drag to pan, zoom and double-click terrain to teleport.",
                    selected: session.maps.mode == mode) { session.maps.chooseMode(mode) }
            }
        }
    }

    private var navigation: some View {
        PixelActionGroup {
            IconActionButton("minus.magnifyingglass",title: "Zoom map out",detail: "Show twice as much map without moving the camera.") { session.maps.zoom(0.5) }
            IconActionButton("plus.magnifyingglass",title: "Zoom map in",detail: "Show the map at twice the scale without moving the camera.") { session.maps.zoom(2) }
            IconActionButton("camera",title: "Center map on camera",detail: "Move the map to the camera without changing zoom or document data.") { session.maps.centerOnCamera() }
            IconActionButton("viewfinder",title: "Fit local map",detail: "Show the current 32-chunk radius.",disabledReason: session.maps.contents[session.maps.projection]?.frame == nil ? "Wait for this map projection to be ready." : nil) { session.maps.fitWorld() }
        }
    }

}
