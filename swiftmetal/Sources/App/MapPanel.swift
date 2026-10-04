import SwiftUI

struct MapPanel: View {
    @ObservedObject var session: EditorSession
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
    @ObservedObject var session: EditorSession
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
            HStack(spacing: 8) {
                PixelPicker(title: "Color",selection: Binding(get: { session.maps.colorStyle.coloring },set: { session.maps.colorStyle.coloring = $0 }),values: MapColoring.allCases)
                    .frame(width: 168).disabled(session.maps.projection.depthAxis != 1)
                Toggle("Contours",isOn: Binding(get: { session.maps.colorStyle.contours },set: { session.maps.colorStyle.contours = $0 })).toggleStyle(.checkbox).font(Appearance.note)
                    .disabled(session.maps.projection.depthAxis != 1).help("Height contours every 8 blocks")
                Toggle("Grid",isOn: Binding(get: { session.maps.chunkGrid },set: { session.maps.chunkGrid = $0 })).toggleStyle(.checkbox).font(Appearance.note)
                Spacer(minLength: 0)
                PixelPicker(title: "Creatures",selection: Binding(get: { session.maps.creatures },set: { session.maps.creatures = $0 }),values: CreatureMarkers.allCases).frame(width: 156)
            }.padding(.horizontal,8).padding(.bottom,8).frame(height: 36)
            MapCanvas(session: session,frame: session.maps.frames[session.maps.projection],image: session.maps.images[session.maps.projection],projection: session.maps.projection,usesMetal: usesMetal)
                .overlay(alignment: .topLeading) {
                    Text(session.maps.status(session.maps.projection))
                        .font(Appearance.note).padding(8).background(Appearance.paper).allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if session.maps.colorStyle.coloring == .height {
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
                .overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(Appearance.muted).frame(height: 1) }
            HStack {
                Text("Drag / trackpad: pan · Wheel / pinch: zoom · Double-click: go · M / Esc: back")
                Spacer(minLength: 8)
            }.font(Appearance.note).padding(.horizontal,8).frame(height: 28)
        }.font(Appearance.body).background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
    }

    private var modes: some View {
        HStack(spacing: 4) {
            Button("Back · M") { session.toggleMap() }.frame(width: 100)
            Text("Surface · Local 32 chunks")
        }.fixedSize()
    }

    private var navigation: some View {
        HStack(spacing: 4) {
            Button("−") { session.maps.zoom(0.5) }.frame(width: 28)
            Button("+") { session.maps.zoom(2) }.frame(width: 28)
            Button("Go to camera") { session.maps.centerOnCamera() }.frame(width: 132)
                .help("Move the map to the camera without changing zoom")
            Button("Fit local") { session.maps.fitWorld() }.frame(width: 104)
                .disabled(session.maps.frames[.top] == nil).help("Show the current 32-chunk radius")
        }.fixedSize()
    }

}
