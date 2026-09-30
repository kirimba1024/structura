import SwiftUI
import CoreGraphics

struct MapPanel: View {
    @ObservedObject var session: EditorSession
    var available: CGSize = CGSize(width: 680,height: 600)
    private var side: CGFloat { session.largeMap ? max(128,min(480,available.width-32,available.height-156)) : min(208,max(112,available.height-96)) }
    private var mapSize: CGSize {
        let ratio = session.mapFrame.map { Double($0.height)/Double($0.width) } ?? 1
        return CGSize(width: ratio > 1 ? side/ratio : side,height: ratio > 1 ? side : side*ratio)
    }
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Button(session.largeMap ? "Close map" : "Map +") { session.toggleMap() }
                if session.largeMap {
                    Button("−") { session.mapRadius = min(16,session.mapRadius*2); session.updateMap(force: true) }
                    Button("+") { session.mapRadius = max(1,session.mapRadius/2); session.updateMap(force: true) }
                    Button("Follow me") { session.centerMap() }.disabled(session.mapPinnedCenter == nil)
                }
                Spacer()
            }
            if session.largeMap {
                HStack {
                    Picker("View",selection: $session.mapProjection) {
                        ForEach(MapProjection.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                    }.onChange(of: session.mapProjection) { _,_ in session.mapSlice = nil; session.updateMap(force: true) }
                    Picker("Mode",selection: $session.mapMode) {
                        ForEach(MapMode.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                    }.onChange(of: session.mapMode) { _,_ in session.updateMap(force: true) }
                    Picker("Creatures",selection: $session.mapCreatures) {
                        ForEach(CreatureMarkers.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                    }.fixedSize().help("Auto shows dots when zoomed out and heads when zoomed in")
                }
                if session.mapMode != .surface {
                    HStack {
                        Text(["X","Y","Z"][session.mapProjection.depthAxis])
                        TextField("Plane",value: Binding(get: {
                            session.mapSlice ?? Int((session.mapPinnedCenter ?? session.camera.position)[session.mapProjection.depthAxis])
                        },set: { session.mapSlice = max(-30_000_000,min(30_000_000,$0)) }),format: .number)
                            .textFieldStyle(.roundedBorder).onSubmit { session.updateMap(force: true) }
                        Button("Show") { session.updateMap(force: true) }
                        Picker("3D",selection: $session.clipMode) {
                            ForEach(ClipMode.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                        }.fixedSize().disabled(session.mapSlice == nil).help("Cut hides the scene beyond this plane; Layer keeps only this layer")
                    }
                }
            }
            ZStack {
                if let image = session.mapImage { Image(decorative: image,scale: 1).resizable().interpolation(.none) }
                else { Color.gray.opacity(0.3) }
                if let frame = session.mapFrame {
                    if session.largeMap && session.mapCreatures != .off {
                        let icons = session.mapCreatures == .icons || session.mapCreatures == .auto && mapSize.width/CGFloat(max(1,frame.width)) >= 4
                        ForEach(Array(frame.entities.enumerated()),id: \.offset) { _,entity in
                            let p = frame.coordinates(entity.position)
                            Button { session.selectMapEntity(entity.position) } label: { marker(entity,icons: icons) }
                                .buttonStyle(.plain).help(entity.name).position(x: p.x*mapSize.width,y: p.y*mapSize.height)
                        }
                    }
                    let camera = session.camera.position
                    let p = frame.coordinates(BlockPosition(x: Int(floor(camera.x)),y: Int(floor(camera.y)),z: Int(floor(camera.z))))
                    Text("▲").foregroundStyle(.red).rotationEffect(.degrees(session.mapProjection == .top || !session.largeMap ? session.camera.yaw+180 : 0))
                        .position(x: p.x*mapSize.width,y: p.y*mapSize.height)
                    if let marker = session.mapMarker {
                        let p = frame.coordinates(marker)
                        Text("+").foregroundStyle(.yellow).position(x: p.x*mapSize.width,y: p.y*mapSize.height)
                    }
                }
            }.frame(width: mapSize.width,height: mapSize.height).clipped().contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture(count: 1)).onEnded { event in
                    switch event {
                    case .first(let value): session.mapClick(value.location,size: mapSize,teleport: true)
                    case .second(let value): session.mapClick(value.location,size: mapSize,teleport: false)
                    }
                })
                .simultaneousGesture(DragGesture(minimumDistance: 8).onEnded { session.panMap($0.translation,size: mapSize) })
                .simultaneousGesture(MagnifyGesture().onEnded { value in
                    guard session.largeMap else { return }
                    session.mapRadius = min(16,max(1,Int((Double(session.mapRadius)/Double(value.magnification)).rounded())))
                    session.updateMap(force: true)
                })
            if session.mapFrame?.loaded != session.mapFrame?.total { ProgressView().controlSize(.mini) }
            Text(session.largeMap ? "Click: select corner · Shift: new · Double-click: go · Drag: pan · Pinch: zoom" : "Click: mark · Double-click: go")
                .font(.system(size: 10)).fixedSize(horizontal: false,vertical: true)
        }.font(Appearance.body).padding(8).frame(width: side+16)
            .background(Appearance.paper)
    }

    @ViewBuilder private func marker(_ entity: MapEntity,icons: Bool) -> some View {
        if icons,let key = entity.icon,let image = session.mapIcons[key] {
            Image(decorative: image,scale: 1).interpolation(.none).frame(width: CGFloat(image.width),height: CGFloat(image.height))
        } else {
            Circle().fill(Color.orange).overlay(Circle().stroke(Color(red: 20/255,green: 24/255,blue: 22/255),lineWidth: 1)).frame(width: 7,height: 7)
        }
    }
}
