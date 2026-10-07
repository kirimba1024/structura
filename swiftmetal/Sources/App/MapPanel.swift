import SwiftUI

struct MapPanel: View {
    @Bindable var session: EditorSession
    var height = Appearance.mapWidth

    var body: some View {
        VStack(spacing: 0) {
            MapCanvas(session: session,frame: session.maps.frame,image: session.maps.image,projection: .top)
                .frame(height: height)
                .overlay(alignment: .topTrailing) {
                    Button { session.toggleMap() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .help("Open map · M").padding(4)
                }
        }.frame(width: Appearance.mapWidth).background(Appearance.paper)
            .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }
}

struct MapWorkspace: View {
    @Bindable var session: EditorSession
    var usesMetal = true

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { modes; Spacer(minLength: 4); navigation }
                VStack(spacing: 4) {
                    HStack { modes; Spacer(minLength: 0) }
                    HStack { Spacer(minLength: 0); navigation }
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).padding(8)
            if session.maps.mode != .isometric { MapSearchPanel(session: session) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { planeControls; Spacer(minLength: 0); displayControls }
                    .fixedSize(horizontal: true,vertical: false)
                VStack(alignment: .leading,spacing: 4) {
                    HStack(spacing: 8) { planeControls; Spacer(minLength: 0) }
                    HStack(spacing: 8) { Spacer(minLength: 0); displayControls }
                }
            }.padding(.horizontal,8).padding(.bottom,8)
            map
                .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted).frame(height: 1) }
            HStack {
                Text("Drag / trackpad: pan · Wheel / pinch: zoom · Double-click: go · M / Esc: back")
                Spacer(minLength: 8)
            }.font(Appearance.note).padding(.horizontal,8).frame(height: 28)
        }.font(Appearance.body).background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
    }

    @ViewBuilder private var planeControls: some View {
        if session.maps.mode == .slice || session.maps.mode == .projection {
            PixelPicker(title: "Plane",selection: Binding(get: { session.maps.projection },set: { session.maps.selectProjection($0) }),values: [MapProjection.top,.north,.south,.east,.west]).frame(width: 156)
            Button("−") { session.maps.setPlane(session.maps.effectivePlane-1) }.frame(width: 28)
            TextField("Coordinate",value: Binding(get: { session.maps.effectivePlane },set: { session.maps.setPlane($0) }),format: .number.grouping(.never)).frame(width: 64)
            Button("+") { session.maps.setPlane(session.maps.effectivePlane+1) }.frame(width: 28)
            Button("Follow") { session.maps.setPlane(nil) }.disabled(session.maps.slice == nil)
                .help("Follow the camera coordinate. Side projections start there; Slice shows only that plane.")
        }
    }

    @ViewBuilder private var displayControls: some View {
        if session.maps.mode != .isometric {
            PixelPicker(title: "Color",selection: Binding(get: { session.maps.colorStyle.coloring },set: { session.maps.colorStyle.coloring = $0 }),
                values: session.maps.mode == .surface && session.maps.projection.depthAxis == 1 ? MapColoring.allCases : [.material,.entities,.items])
                .frame(width: 200)
        }
        if session.maps.mode == .surface {
            Toggle("Contours",isOn: Binding(get: { session.maps.colorStyle.contours },set: { session.maps.colorStyle.contours = $0 })).toggleStyle(.checkbox).font(Appearance.note)
                .disabled(session.maps.projection.depthAxis != 1).help("Height contours every 8 blocks")
        }
        if session.maps.mode == .isometric {
            Button("Rotate left") { session.maps.isometricTurn = (session.maps.isometricTurn+3)%4 }
            Button("Rotate right") { session.maps.isometricTurn = (session.maps.isometricTurn+1)%4 }
        }
        Toggle("Grid",isOn: Binding(get: { session.maps.chunkGrid },set: { session.maps.chunkGrid = $0 })).toggleStyle(.checkbox).font(Appearance.note)
        if session.maps.mode != .isometric {
                    PixelPicker(title: "Creatures",selection: Binding(get: { session.maps.creatures },set: { session.maps.creatures = $0 }),values: CreatureMarkers.allCases).frame(width: 180)
        }
    }

    private var map: some View {
        Group {
                if session.maps.mode == .isometric { MapIsometricCanvas(session: session) }
                else {
                MapCanvas(session: session,frame: session.maps.frames[session.maps.projection],image: session.maps.images[session.maps.projection],projection: session.maps.projection,usesMetal: usesMetal)
                .overlay(alignment: .topLeading) {
                    Text(session.maps.status(session.maps.projection))
                        .font(Appearance.note).padding(8).background(Appearance.paper).allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if session.maps.colorStyle.coloring.isDensity {
                        VStack(alignment: .trailing,spacing: 4) {
                            Text("Known \(session.maps.colorStyle.coloring == .items ? "item stacks" : "entities") / 16 × 16 projected cells")
                            HStack(spacing: 6) {
                                ForEach([0,1,4,16,64],id: \.self) { count in
                                    let color = MapObjectDensity.color(count)
                                    Rectangle().fill(Color(red: Double(color.x)/255,green: Double(color.y)/255,blue: Double(color.z)/255)).frame(width: 12,height: 8)
                                    Text(count == 64 ? "64+" : String(count))
                                }
                            }
                            Text("Current map bounds · up to 4,096 markers · not server tick time")
                        }.font(Appearance.note).padding(8).background(Appearance.paper)
                    }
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
                    }
                }
                }
            }
    }

    private var modes: some View {
        HStack(spacing: 4) {
            Button("Back · M") { session.toggleMap() }.frame(width: 100)
            PixelPicker(title: "View",selection: Binding(get: { session.maps.mode },set: { session.maps.chooseMode($0) }),values: [MapMode.surface,.slice,.projection,.isometric]).frame(width: 184)
        }.fixedSize()
    }

    private var navigation: some View {
        HStack(spacing: 4) {
            Button("−") { session.maps.zoom(0.5) }.frame(width: 28)
            Button("+") { session.maps.zoom(2) }.frame(width: 28)
            Button("Go to camera") { session.maps.centerOnCamera() }.frame(width: 132)
                .help("Move the map to the camera without changing zoom")
            Button("Fit local") { session.maps.fitWorld() }.frame(width: 104)
                .disabled(session.maps.frames[session.maps.projection] == nil).help("Show the current 32-chunk radius")
        }.fixedSize()
    }

}
