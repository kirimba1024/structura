import SwiftUI
import CoreGraphics

struct MapPanel: View {
    @ObservedObject var session: EditorSession
    var available: CGSize = CGSize(width: 680,height: 600)
    private var side: CGFloat { session.largeMap ? max(128,min(480,available.width-32,available.height-112)) : min(208,max(112,available.height-96)) }
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Button(session.largeMap ? "Close map" : "Map +") { session.largeMap.toggle(); session.updateMap(force: true) }
                if session.largeMap {
                    Button("−") { session.mapRadius = min(16,session.mapRadius*2); session.updateMap(force: true) }
                    Button("+") { session.mapRadius = max(2,session.mapRadius/2); session.updateMap(force: true) }
                }
                Spacer()
                Text(session.mapSlice == nil || !session.largeMap ? "TOP" : "Y \(session.mapSlice!)")
            }
            if session.largeMap {
                HStack {
                    Toggle("Slice",isOn: Binding(get: { session.mapSlice != nil },set: { session.mapSlice = $0 ? Int(session.camera.position.y) : nil; session.updateMap(force: true) }))
                    if session.mapSlice != nil {
                        Slider(value: Binding(get: { Double(session.mapSlice ?? 64) },set: { session.mapSlice = Int($0) }),in: -64...319,step: 1) { editing in
                            if !editing { session.updateMap(force: true) }
                        }
                    }
                }
            }
            GeometryReader { geometry in
                ZStack {
                    if let image = session.mapImage {
                        Image(decorative: image,scale: 1).resizable().interpolation(.none)
                    } else { Color.gray.opacity(0.3) }
                    if let frame = session.mapFrame {
                        let x = (session.camera.position.x-Double(frame.origin.x*16))/Double(frame.width)*geometry.size.width
                        let z = (session.camera.position.z-Double(frame.origin.z*16))/Double(frame.width)*geometry.size.height
                        Text("▲").foregroundStyle(.red).rotationEffect(.degrees(session.camera.yaw+180)).position(x: x,y: z)
                        if let marker = session.mapMarker {
                            Text("+").foregroundStyle(.yellow).position(
                                x: Double(marker.x-frame.origin.x*16)/Double(frame.width)*geometry.size.width,
                                y: Double(marker.z-frame.origin.z*16)/Double(frame.width)*geometry.size.height)
                        }
                    }
                }.clipped().contentShape(Rectangle()).gesture(
                    SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture(count: 1)).onEnded { event in
                        switch event {
                        case .first(let value): session.mapClick(value.location,size: geometry.size,teleport: true)
                        case .second(let value): session.mapClick(value.location,size: geometry.size,teleport: false)
                        }
                    })
            }.frame(width: side,height: side)
            if session.mapFrame?.loaded != session.mapFrame?.total { ProgressView().controlSize(.mini) }
            Text("Click: mark · Double-click: go").font(.system(size: 10))
        }.font(.custom("Monocraft",size: 12)).padding(8)
            .frame(width: side+16)
            .background(Color(red: 0.94,green: 0.93,blue: 0.84))
    }
}
