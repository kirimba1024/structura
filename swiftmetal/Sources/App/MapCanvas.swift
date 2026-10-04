import SwiftUI

struct MapCanvas: View {
    @ObservedObject var session: EditorSession
    let frame: MapFrame?
    let image: CGImage?
    let projection: MapProjection
    var enlargeOnClick = false
    var usesMetal = true
    @Environment(\.displayScale) private var displayScale
    @GestureState private var magnification = 1.0
    @GestureState private var anchor = UnitPoint.center
    @GestureState private var translation = CGSize.zero

    var body: some View {
        GeometryReader { geometry in
            let side = max(1,min(geometry.size.width,geometry.size.height))
            let size = !session.maps.shown ? geometry.size : CGSize(width: side,height: side)
            TimelineView(.animation(minimumInterval: 1.0/60,paused: session.maps.shown)) { _ in
            let camera = session.camera
            let region = visibleRegion(size,camera: camera)
            let gpu = usesMetal && frame.map(compatible) == true
            Canvas { context,_ in
                if !gpu { context.fill(Path(CGRect(origin: .zero,size: size)),with: .color(Appearance.highlight)) }
                if !gpu,let image,let frame,compatible(frame) {
                    draw(image,frame: frame,region: region,size: size,context: &context)
                }
                if session.maps.chunkGrid { drawGrid(region,size: size,context: &context) }
                drawMarkers(region,size: size,camera: camera,context: &context)
            }.background {
                if gpu,let frame { MapMetalLayer(frame: frame,region: region).allowsHitTesting(false) }
                else { Appearance.highlight }
            }.frame(width: size.width,height: size.height).contentShape(Rectangle())
                .onChange(of: session.maps.shown ? Int(min(1536,max(512,size.width*displayScale))) : 0,initial: true) { _,value in
                    if value > 0 { session.maps.setDetailResolution(value) }
                }
                .background(MapScrollInput(enabled: session.maps.shown || projection.depthAxis != 1,zoomOnly: !session.maps.shown) { motion,point,size in
                    if !session.maps.shown,case .zoom(let factor) = motion { session.maps.zoomCrossSection(projection,factor: factor) }
                    else { session.maps.scroll(motion,size: size,projection: projection,anchor: SIMD2(point.x/size.width,point.y/size.height)) }
                })
                .gesture(SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture(count: 1)).onEnded { event in
                    switch event {
                    case .first(let value): click(value.location,size: size,region: region,teleport: true)
                    case .second(let value):
                        if enlargeOnClick { session.openMap(projection) }
                        else { click(value.location,size: size,region: region,teleport: false) }
                    }
                })
                .simultaneousGesture(DragGesture(minimumDistance: 4).updating($translation) { value,state,_ in
                    if session.maps.shown { state = value.translation }
                }.onEnded { value in session.maps.pan(value.translation,size: size,projection: projection) })
                .simultaneousGesture(MagnifyGesture().updating($magnification) { value,state,_ in
                    let scale = Double(value.magnification)
                    if session.maps.shown,scale.isFinite,scale > 0 { state = min(64,max(0.015625,scale)) }
                }.updating($anchor) { value,state,_ in state = value.startAnchor }.onEnded { value in
                    if session.maps.shown { session.maps.zoom(Double(value.magnification),projection: projection,anchor: SIMD2(value.startAnchor.x,value.startAnchor.y)) }
                    else { session.maps.zoomCrossSection(projection,factor: Double(value.magnification)) }
                })
                .frame(width: geometry.size.width,height: geometry.size.height).background(Appearance.highlight).clipped()
            }
        }
    }

    private func compatible(_ frame: MapFrame) -> Bool {
        !session.maps.shown || (frame.geometry?.mode ?? .surface) == session.maps.mode
    }

    private func visibleRegion(_ size: CGSize,camera: FlightCamera) -> MapViewRegion {
        let mini = session.editing?.structure != nil && projection == .top ? frame?.region : nil
        let side = projection.depthAxis != 1 ? session.maps.crossSectionRegion(at: camera.position,projection: projection,aspect: Double(size.height/max(1,size.width))) : nil
        var base = session.maps.shown ? session.maps.region(projection) : mini ?? side ?? MapViewRegion(center: camera.position,span: 192,projection: projection)
        if !session.maps.shown,projection.depthAxis == 1 {
            base = MapViewRegion(center: base.center,span: base.span,projection: projection,verticalSpan: base.span*size.height/max(1,size.width))
        }
        let zoomed = base.zoomed(by: magnification,at: SIMD2(anchor.x,anchor.y),maximumSpan: session.maps.shown ? session.maps.maximumSpan(projection) : 60_000_000)
        return MapViewRegion(center: zoomed.panned(SIMD2(translation.width/size.width,translation.height/size.height)),span: zoomed.span,projection: projection,verticalSpan: zoomed.verticalSpan)
    }

    private func draw(_ image: CGImage,frame: MapFrame,region: MapViewRegion,size: CGSize,context: inout GraphicsContext) {
        let source = frame.region,p = region.coordinates(source.center)
        let width = Double(frame.geometry?.bounds.dimensions[projection.horizontalAxis] ?? frame.width)*size.width/region.span
        let height = Double(frame.geometry?.bounds.dimensions[projection.verticalAxis] ?? frame.height)*size.height/region.height
        let rect = CGRect(x: p.x*size.width-width/2,y: p.y*size.height-height/2,width: width,height: height)
        var known = Path()
        for area in frame.coverage {
            known.addRect(CGRect(x: rect.minX+Double(area.x)*width/Double(frame.width),y: rect.minY+Double(area.y)*height/Double(frame.height),
                                 width: Double(area.width)*width/Double(frame.width),height: Double(area.height)*height/Double(frame.height)))
        }
        context.fill(known,with: .color(Appearance.highlight))
        context.draw(Image(decorative: image,scale: 1).interpolation(.none),in: rect)
    }

    private func click(_ point: CGPoint,size: CGSize,region: MapViewRegion,teleport: Bool) {
        guard MapInteraction.contains(point,size: size) else { return }
        if !session.maps.shown,projection.depthAxis != 1,
           frame?.geometry?.mode != .projection,
           frame?.geometry?.plane != Int(floor(session.camera.position[projection.depthAxis])) { return }
        if !teleport,session.maps.creatures != .off,let frame,compatible(frame),
           let hit = MapMarkerLayout.visible(frame.entities,region: region,size: size,icons: usesIcons(region,size: size)).min(by: {
               hypot($0.point.x-point.x,$0.point.y-point.y) < hypot($1.point.x-point.x,$1.point.y-point.y)
           }),hypot(hit.point.x-point.x,hit.point.y-point.y) <= (usesIcons(region,size: size) ? 12 : 7) {
            session.selectMapEntity(hit.entity.position); return
        }
        let world = region.position(SIMD2(point.x/size.width,point.y/size.height))
        var position = BlockPosition(x: Int(floor(world.x)),y: Int(floor(world.y)),z: Int(floor(world.z)))
        var exact = false
        for frame in [frame,session.maps.mode == .surface ? session.maps.overviewFrames[projection] : nil].compactMap({ $0 }) where compatible(frame) {
            let unit = frame.coordinates(position)
            if let known = session.maps.exactPosition(in: frame,x: unit.x,z: unit.y) {
                position = known
                exact = true
                break
            }
        }
        session.mapClick(position,teleport: teleport,exact: exact,projection: projection)
    }

    private func usesIcons(_ region: MapViewRegion,size: CGSize) -> Bool {
        session.maps.creatures == .icons || session.maps.creatures == .auto && size.width/region.span >= 1.5
    }

    private func drawGrid(_ region: MapViewRegion,size: CGSize,context: inout GraphicsContext) {
        guard size.width/region.span*16 >= 8 else { return }
        var path = Path()
        let a = region.position(.zero),b = region.position(SIMD2(repeating: 1))
        for axis in [projection.horizontalAxis,projection.verticalAxis] {
            let lower = Int(floor(min(a[axis],b[axis])/16)),upper = Int(ceil(max(a[axis],b[axis])/16))
            guard upper-lower < 256 else { continue }
            for coordinate in lower...upper {
                var first = a,last = b
                first[axis] = Double(coordinate*16); last[axis] = first[axis]
                let p = region.coordinates(first),q = region.coordinates(last)
                path.move(to: CGPoint(x: p.x*size.width,y: p.y*size.height))
                path.addLine(to: CGPoint(x: q.x*size.width,y: q.y*size.height))
            }
        }
        context.stroke(path,with: .color(Appearance.ink.opacity(0.35)),lineWidth: 1)
    }

    private func drawMarkers(_ region: MapViewRegion,size: CGSize,camera: FlightCamera,context: inout GraphicsContext) {
        if session.maps.creatures != .off,let frame,compatible(frame) {
            let icons = usesIcons(region,size: size)
            for marker in MapMarkerLayout.visible(frame.entities,region: region,size: size,icons: icons) {
                let p = marker.point
                if icons,let key = marker.entity.icon,let image = session.maps.icons[key] {
                    let scale = 24/Double(max(image.width,image.height))
                    let width = Double(image.width)*scale,height = Double(image.height)*scale
                    context.draw(Image(decorative: image,scale: 1).interpolation(.none),in: CGRect(x: p.x-width/2,y: p.y-height/2,width: width,height: height))
                } else {
                    let dot = Path(CGRect(x: floor(p.x)-2,y: floor(p.y)-2,width: 5,height: 5))
                    context.fill(dot,with: .color(.orange)); context.stroke(dot,with: .color(Appearance.ink),lineWidth: 1)
                }
            }
        }
        let p = region.coordinates(camera.position)
        let pointerPoint = SIMD2(min(0.97,max(0.03,p.x)),min(0.94,max(0.06,p.y)))
        if p.y < 0 || p.y > 1 {
            context.draw(Text("Y \(Int(floor(camera.position.y)))").font(Appearance.note).foregroundStyle(Appearance.ink),
                         at: CGPoint(x: size.width-8,y: pointerPoint.y*size.height),anchor: .trailing)
        }
        var pointer = context
        pointer.translateBy(x: pointerPoint.x*size.width,y: pointerPoint.y*size.height)
        let direction = MapInteraction.cameraDirection(camera.forward,projection: projection)
        pointer.rotate(by: .radians(atan2(direction.x,-direction.y)))
        var arrow = Path()
        arrow.move(to: CGPoint(x: 0,y: -7)); arrow.addLine(to: CGPoint(x: 5,y: 5))
        arrow.addLine(to: CGPoint(x: 0,y: 2)); arrow.addLine(to: CGPoint(x: -5,y: 5)); arrow.closeSubpath()
        pointer.fill(arrow,with: .color(.red))
        if let marker = session.maps.marker {
            let p = region.coordinates(marker.vector)
            context.draw(Text("+").font(.system(size: 18,weight: .bold)).foregroundStyle(.yellow),at: CGPoint(x: p.x*size.width,y: p.y*size.height))
        }
    }
}

enum MapMarkerLayout {
    struct Marker { let entity: MapEntity; let point: CGPoint }
    static func visible(_ entities: [MapEntity],region: MapViewRegion,size: CGSize,icons: Bool) -> [Marker] {
        let spacing = icons ? 24.0 : 8.0
        var occupied = Set<SIMD2<Int>>(),result: [Marker] = []
        for entity in entities {
            let unit = region.coordinates(entity.position.vector)
            guard unit.x >= 0,unit.x <= 1,unit.y >= 0,unit.y <= 1 else { continue }
            let point = CGPoint(x: unit.x*size.width,y: unit.y*size.height)
            let extent = spacing*region.span/max(1,size.width)
            let p = entity.position.vector
            let cell = SIMD2(Int(floor(p[region.projection.horizontalAxis]/extent)),Int(floor(p[region.projection.verticalAxis]/extent)))
            if occupied.insert(cell).inserted { result.append(Marker(entity: entity,point: point)) }
        }
        return result
    }
}
