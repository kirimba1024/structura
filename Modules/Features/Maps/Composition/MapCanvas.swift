import Maps
import PixelUI
import Voxel
import Meshing
import MapsCore
import Assets
import WorldModel
import SwiftUI

struct MapCanvas: View {
    @Bindable var session: DocumentSession
    let frame: MapFrame?
    let image: CGImage?
    let projection: MapProjection
    var usesMetal = true
    var labelExclusions: [CGRect] = []
    @Environment(\.displayScale) private var displayScale
    @GestureState private var magnification = 1.0
    @GestureState private var anchor = UnitPoint.center
    @GestureState private var translation = CGSize.zero
    @State private var gpuFrame: MapFrame?
    @State private var hovered: WorldEntity?

    private var presentedFrame: MapFrame? {
        let candidate = usesMetal ? gpuFrame : frame
        return candidate.flatMap { compatible($0) ? $0 : nil }
    }

    var body: some View {
        GeometryReader { geometry in
            let side = max(1,min(geometry.size.width,geometry.size.height))
            let size = !session.maps.shown ? geometry.size : CGSize(width: side,height: side)
            let camera = session.cameraPresentation
            let region = visibleRegion(size,camera: camera)
            let gpu = usesMetal && frame.map(compatible) == true
            let exclusions = labelExclusions.map { $0.offsetBy(dx: -(geometry.size.width-size.width)/2,dy: -(geometry.size.height-size.height)/2) }
            Canvas { context,_ in
                if !gpu { context.fill(Path(CGRect(origin: .zero,size: size)),with: .color(Appearance.highlight)) }
                if !gpu,let image,let frame,compatible(frame) {
                    draw(image,frame: frame,region: region,size: size,context: &context)
                }
                if session.maps.chunkGrid { drawGrid(region,size: size,context: &context) }
                drawMarkers(region,size: size,camera: camera,frame: presentedFrame,excluding: exclusions,context: &context)
            }.background {
                if gpu,let frame {
                    MapMetalLayer(frame: frame,region: region,reportIssue: { session.issues.report($0,code: "map.graphics") }) { gpuFrame = $0 }
                        .allowsHitTesting(false)
                }
                else { Appearance.highlight }
            }.frame(width: size.width,height: size.height).contentShape(Rectangle())
                .onChange(of: session.maps.shown ? Int(min(1536,max(512,size.width*displayScale))) : 0,initial: true) { _,value in
                    if value > 0 { session.maps.setDetailResolution(value) }
                }
                .background(MapScrollInput(enabled: true,zoomOnly: !session.maps.shown,click: { point,size,count,_ in
                    click(point,size: size,region: region,teleport: count > 1)
                }) { motion,point,size in
                    session.maps.scroll(motion,size: size,projection: projection,anchor: SIMD2(point.x/size.width,point.y/size.height),frame: presentedFrame)
                })
                .simultaneousGesture(DragGesture(minimumDistance: 4).updating($translation) { value,state,_ in
                    state = value.translation
                }.onEnded { value in session.maps.pan(value.translation,size: size,frame: presentedFrame,projection: projection) })
                .simultaneousGesture(MagnifyGesture().updating($magnification) { value,state,_ in
                    let scale = Double(value.magnification)
                    if scale.isFinite,scale > 0 { state = min(64,max(0.015625,scale)) }
                }.updating($anchor) { value,state,_ in state = value.startAnchor }.onEnded { value in
                    session.maps.scroll(.zoom(Double(value.magnification)),size: size,projection: projection,anchor: SIMD2(value.startAnchor.x,value.startAnchor.y),frame: presentedFrame)
                })
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        hovered = presentedFrame.flatMap { frame in
                            MapMarkerLayout.hit(point,entities: markerEntities(frame),region: region,size: size,icons: usesIcons(region,size: size),selected: selectedEntity)?.entity
                        }
                    case .ended: hovered = nil
                    }
                }
                .frame(width: geometry.size.width,height: geometry.size.height).background(Appearance.highlight).clipped()
        }
    }

    private func compatible(_ frame: MapFrame) -> Bool {
        let source = MapPresentation(frame)
        return source.projection == projection && (!session.maps.shown || source.mode == session.maps.mode)
    }

    private func visibleRegion(_ size: CGSize,camera: CameraPresentation) -> MapViewRegion {
        let base = session.maps.shown ? session.maps.region(projection) : session.maps.miniRegion(at: camera.position,projection: projection,size: size,frame: presentedFrame)
        let zoomed = base.zoomed(by: magnification,at: SIMD2(anchor.x,anchor.y))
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
        let frame = presentedFrame
        guard MapInteraction.contains(point,size: size) else { return }
        if !session.maps.shown,projection.depthAxis != 1,
           frame?.geometry?.mode != .projection,
           frame?.geometry?.plane != Int(floor(session.camera.position[projection.depthAxis])) { return }
        if session.maps.creatures != .off,let frame,compatible(frame),
           let hit = MapMarkerLayout.hit(point,entities: markerEntities(frame),region: region,size: size,icons: usesIcons(region,size: size),selected: selectedEntity) {
            if teleport { session.teleportMapEntity(hit) }
            else { session.selectMapEntity(hit) }
            return
        }
        let world = region.position(SIMD2(point.x/size.width,point.y/size.height))
        guard var position = try? BlockPosition.containing(world) else { return }
        var exact = false
        if let frame,compatible(frame) {
            let unit = frame.coordinates(position)
            if let known = session.maps.exactPosition(in: frame,x: unit.x,z: unit.y) {
                position = known
                exact = true
            }
        }
        session.mapClick(position,teleport: teleport,exact: exact,projection: projection)
    }

    private var selectedEntity: WorldEntity? { session.scenePlayer.selected == nil ? session.editing?.selectedEntity : session.scenePlayer.entity }

    private func markerEntities(_ frame: MapFrame) -> [MapEntity] {
        var result = session.maps.visibleEntities(frame)
        if let entity = session.scenePlayer.entity,let player = session.scenePlayer.displayed {
            result.insert(MapEntity(name: player.name,position: .init(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z))),entity: entity),at: 0)
        }
        return result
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

    private func drawMarkers(_ region: MapViewRegion,size: CGSize,camera: CameraPresentation,frame: MapFrame?,excluding exclusions: [CGRect],context: inout GraphicsContext) {
        let selectedEntity = self.selectedEntity,hovered = self.hovered,images = session.maps.icons
        if session.maps.creatures != .off,let frame,compatible(frame) {
            let icons = usesIcons(region,size: size)
            let markers = MapMarkerLayout.visible(markerEntities(frame),region: region,size: size,icons: icons,selected: selectedEntity)
            for marker in markers {
                let p = marker.point
                let selected = MapMarkerLayout.same(marker.entity.entity,selectedEntity)
                let active = MapMarkerLayout.same(marker.entity.entity,hovered)
                let below = MapMarkerLayout.heightBelowSurface(marker.entity,frame: frame).map { $0 > 0 } == true
                var iconContext = context
                if below { iconContext.opacity = 0.55 }
                if selected || active {
                    let outline = Path(CGRect(x: p.x-14,y: p.y-14,width: 28,height: 28))
                    context.stroke(outline,with: .color(.black),lineWidth: 4)
                    context.stroke(outline,with: .color(selected ? .yellow : .cyan),lineWidth: 2)
                }
                if icons,let key = marker.entity.icon,let image = images[key] {
                    let scale = 24/Double(max(image.width,image.height))
                    let width = Double(image.width)*scale,height = Double(image.height)*scale
                    iconContext.draw(Image(decorative: image,scale: 1).interpolation(.none),in: CGRect(x: p.x-width/2,y: p.y-height/2,width: width,height: height))
                } else {
                    let dot = Path(CGRect(x: floor(p.x)-2,y: floor(p.y)-2,width: 5,height: 5))
                    iconContext.fill(dot,with: .color(.orange)); iconContext.stroke(dot,with: .color(Appearance.ink),lineWidth: 1)
                }
            }
            var occupied = markers.map { CGRect(x: $0.point.x-13,y: $0.point.y-13,width: 26,height: 26) }
            for marker in markers {
                let selected = MapMarkerLayout.same(marker.entity.entity,selectedEntity)
                let active = MapMarkerLayout.same(marker.entity.entity,hovered)
                let player = marker.entity.entity?.id == "minecraft:player"
                guard selected || active || player || icons else { continue }
                let text = context.resolve(Text(MapMarkerLayout.label(marker.entity,frame: frame)).font(Appearance.note).foregroundStyle(selected ? .yellow : active ? .cyan : .white))
                let measured = text.measure(in: CGSize(width: max(1,min(220,size.width-16)),height: 30))
                let rect = MapMarkerLayout.labelRect(at: marker.point,textSize: measured,size: size,excluding: exclusions)
                guard !exclusions.contains(where: { $0.intersects(rect) }) else { continue }
                guard selected || active || !occupied.contains(where: { $0.intersects(rect) }) else { continue }
                context.fill(Path(rect),with: .color(.black.opacity(0.8)))
                context.draw(text,in: rect.insetBy(dx: 4,dy: 2))
                occupied.append(rect)
            }
        }
        let p = region.coordinates(camera.position)
        let pointerPoint = SIMD2(min(0.97,max(0.03,p.x)),min(0.94,max(0.06,p.y)))
        if projection.depthAxis != 1,p.y < 0 || p.y > 1 {
            let text = context.resolve(Text("Y \(Int(floor(camera.position.y)))").font(Appearance.note).foregroundStyle(.white))
            let measured = text.measure(in: CGSize(width: max(1,size.width-8),height: 30))
            let point = CGPoint(x: pointerPoint.x*size.width,y: pointerPoint.y*size.height)
            let rect = MapMarkerLayout.labelRect(at: point,textSize: measured,size: size,below: p.y < 0,excluding: exclusions)
            if !exclusions.contains(where: { $0.intersects(rect) }) {
                context.fill(Path(rect),with: .color(.black.opacity(0.8)))
                context.draw(text,in: rect.insetBy(dx: 4,dy: 2))
            }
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
            let p = region.coordinates(marker.vector+0.5)
            context.draw(Text("+").font(.system(size: 18,weight: .bold)).foregroundStyle(.yellow),at: CGPoint(x: p.x*size.width,y: p.y*size.height))
        }
    }

}

enum MapMarkerLayout {
    struct Marker { let entity: MapEntity; let point: CGPoint }
    static func same(_ first: WorldEntity?,_ second: WorldEntity?) -> Bool {
        guard let first,let second else { return false }
        if let a = EntityIdentity(first.data),let b = EntityIdentity(second.data) { return a == b }
        return first == second
    }
    static func labelRect(at point: CGPoint,textSize: CGSize,size: CGSize,below: Bool = false,excluding exclusions: [CGRect] = []) -> CGRect {
        let width = min(max(1,size.width-8),textSize.width+8),height = textSize.height+4
        let x = min(max(4,point.x-width/2),max(4,size.width-width-4))
        let y = below || point.y-16-height < 4 ? point.y+16 : point.y-16-height
        func rect(_ x: CGFloat,_ y: CGFloat) -> CGRect {
            CGRect(x: min(max(4,x),max(4,size.width-width-4)),y: min(max(4,y),max(4,size.height-height-4)),width: width,height: height)
        }
        let preferred = rect(x,y)
        var candidates = [preferred,rect(x,point.y+16),rect(x,point.y-16-height),rect(point.x+16,point.y-height/2),rect(point.x-16-width,point.y-height/2)]
        for area in exclusions {
            candidates += [rect(x,area.maxY+4),rect(x,area.minY-height-4),rect(area.minX-width-4,y),rect(area.maxX+4,y)]
        }
        return candidates.first { candidate in !exclusions.contains { $0.intersects(candidate) } } ?? preferred
    }
    static func heightBelowSurface(_ entity: MapEntity,frame: MapFrame) -> Int? {
        guard (frame.geometry?.mode ?? .surface) == .surface,(frame.geometry?.projection ?? .top).depthAxis == 1 else { return nil }
        let unit = frame.coordinates(entity.position)
        guard let surface = frame.exactPosition(x: unit.x,z: unit.y) else { return nil }
        return surface.y+1-entity.position.y
    }
    static func label(_ entity: MapEntity,frame: MapFrame) -> String {
        let height = heightBelowSurface(entity,frame: frame)
        let surface = (frame.geometry?.mode ?? .surface) == .surface && (frame.geometry?.projection ?? .top).depthAxis == 1
        let detail = height.map { $0 > 0 ? " · \($0) below surface" : "" } ?? (surface ? " · surface unknown" : "")
        return entity.name+" · Y \(entity.position.y)"+detail
    }
    static func hit(_ point: CGPoint,entities: [MapEntity],region: MapViewRegion,size: CGSize,icons: Bool,selected: WorldEntity? = nil) -> MapEntity? {
        let radius = icons ? 12.0 : 7.0
        return visible(entities,region: region,size: size,icons: icons,selected: selected)
            .filter { abs($0.point.x-point.x) <= radius && abs($0.point.y-point.y) <= radius }
            .min { hypot($0.point.x-point.x,$0.point.y-point.y) < hypot($1.point.x-point.x,$1.point.y-point.y) }?.entity
    }
    static func visible(_ entities: [MapEntity],region: MapViewRegion,size: CGSize,icons: Bool,selected: WorldEntity? = nil) -> [Marker] {
        let spacing = icons ? 24.0 : 8.0
        var occupied = Set<SIMD2<Int>>(),result: [Marker] = []
        let ordered = selected == nil ? entities : entities.sorted { same($0.entity,selected) && !same($1.entity,selected) }
        for entity in ordered {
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
