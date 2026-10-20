import Voxel
import Meshing
import Minecraft
import Rendering
import WorldModel
import AppKit
import simd

@MainActor  package final class PlacementGizmo: NSView {
    private static let handleHitRadius: CGFloat = 9
    package struct Target: Equatable {
        package let document: ObjectIdentifier
        package let selection: UInt64
        package let player: String?
        package init(document: ObjectIdentifier, selection: UInt64, player: String?) {
            self.document = document
            self.selection = selection
            self.player = player
        }
    }
    package struct Handle {
        package let axis: Int
        package let start: CGPoint
        package let end: CGPoint
        package init(axis: Int, start: CGPoint, end: CGPoint) {
            self.axis = axis
            self.start = start
            self.end = end
        }
    }
    package struct RingDrag {
        package let ring: GizmoProjection.Ring
        package let rotation: SIMD2<Double>
        package let startAngle: Double
        package var gesture: RotationGesture
        package var amount = 0.0
        package init(ring: GizmoProjection.Ring, rotation: SIMD2<Double>, startAngle: Double, gesture: RotationGesture, amount: Double = 0.0) {
            self.ring = ring
            self.rotation = rotation
            self.startAngle = startAngle
            self.gesture = gesture
            self.amount = amount
        }
    }
    package struct QuarterTurn: Equatable {
        package let axis: BlockAxis
        package let quarters: Int
        package let counterclockwise: Bool
        package let rect: CGRect
        package var point: CGPoint { CGPoint(x: rect.midX,y: rect.midY) }
    }
    package struct LookDrag {
        package let projection: GizmoProjection
        package let look: GizmoProjection.Look
        package let start: SIMD3<Double>
        package var angles: SIMD2<Double>
    }
    package var move: ((SIMD3<Double>) -> Void)?
    package var started: (() -> Void)?
    package var finished: (() -> Void)?
    package var cancelled: (() -> Void)?
    package var rotate: ((SIMD2<Double>) -> Void)?
    package var rotateBlocks: ((BlockAxis,Int) -> Void)?
    package var acceptsTarget: ((Target?) -> Bool)?
    package private(set) var projection: GizmoProjection?
    package private(set) var handles: [Handle] = []
    package private(set) var hoveredAxis: Int?
    package private(set) var hoveredHandle = false
    package private(set) var ringDrag: RingDrag?
    package private(set) var quarterTurns: [QuarterTurn] = []
    package private(set) var hoveredTurn: QuarterTurn?
    package private(set) var lookHovered = false
    package private(set) var lookDrag: LookDrag?
    package private(set) var translationDelta: Double?
    private var rotation = SIMD2<Double>.zero
    private var rotationSenses = [1,1,1]
    private var snapping = true
    private var isEntity = false
    private var changed = false
    private var origin: SIMD3<Double>?
    private var dragging: (handle: Handle,origin: SIMD3<Double>,constraint: ConstraintDrag,projection: GizmoProjection)?
    private var pressedTurn: QuarterTurn?
    private var tracking: NSTrackingArea?
    private var target: Target?
    package private(set) var bodyBox: OutlineBox?
    private struct LayoutKey: Equatable {
        let position: SIMD3<Double>
        let forward: SIMD3<Float>
        let aspect: Float
        let span: Float?
        let bounds: CGRect
        let selection: BlockSelection?
        let pose: EntityPose?
        let pitch: Bool
        let discrete: Bool
        let lookOrigin: SIMD3<Double>?
        let snap: Bool
        let pivot: SIMD3<Double>?
        let box: OutlineBox?
        let axes: Set<BlockAxis>
        let controls: CGRect?
    }
    private var layoutKey: LayoutKey?
    package var isDragging: Bool { dragging != nil || ringDrag != nil || lookDrag != nil || pressedTurn != nil }
    package override var isOpaque: Bool { false }

    package func update(camera: CameraSnapshot,selection: BlockSelection?,pose: EntityPose? = nil,pitch: Bool = true,snap: Bool = true,pivot: SIMD3<Double>? = nil,box: OutlineBox? = nil,target: Target? = nil,rotationAxes: Set<BlockAxis> = BlockAxis.all,controlBounds: CGRect? = nil,lookOrigin: SIMD3<Double>? = nil,discrete: Bool = false) {
        if self.target != target { cancelGesture(); self.target = target; layoutKey = nil }
        guard ringDrag == nil,lookDrag == nil,pressedTurn == nil else { return }
        let key = LayoutKey(position: camera.position,forward: camera.forward,aspect: camera.aspect,span: camera.orthographicSpan,bounds: bounds,
            selection: selection,pose: pose,pitch: pitch,discrete: discrete,lookOrigin: lookOrigin,snap: snap,pivot: pivot,box: box,axes: rotationAxes,controls: controlBounds)
        guard layoutKey != key else { return }
        layoutKey = key
        snapping = snap; isEntity = pose != nil
        rotation = pose.map { SIMD2($0.yaw,$0.pitch) } ?? .zero
        origin = pose?.position ?? selection?.lower.vector
        bodyBox = box ?? selection.map { OutlineBox($0) }
        guard let origin else {
            if projection != nil || !handles.isEmpty || hoveredAxis != nil {
                projection = nil; handles = []; quarterTurns = []; hoveredTurn = nil; hoveredAxis = nil; needsDisplay = true
            }
            return
        }
        let center: SIMD3<Double>
        let extent: Double
        if let pose {
            center = box.map { ($0.lower+$0.upper)/2 } ?? pose.position+SIMD3(0,0.6,0)
            extent = box.map { simd_length($0.upper-$0.lower)/2 } ?? 0.8
        } else if let selection {
            center = pivot ?? selection.lower.vector+GridRotation.identity.pivot(size: selection.dimensions)
            extent = simd_length(SIMD3<Double>(selection.dimensions))/2
        } else { center = origin; extent = 0 }
        projection = GizmoProjection(camera: camera,bounds: bounds,center: center,extent: extent,pose: pose,pitch: pitch,axes: rotationAxes,lookOrigin: lookOrigin,discrete: discrete)
        guard let projection else { handles = []; quarterTurns = []; hoveredTurn = nil; needsDisplay = true; return }
        if !projection.rings.contains(where: { $0.axis == hoveredAxis }) { hoveredAxis = nil }
        let area = (controlBounds ?? bounds).insetBy(dx: 12,dy: 12)
        var placed: [Handle] = []
        for axis in 0..<3 {
            var vector = SIMD3<Double>.zero; vector[axis] = 1
            let anchor = isEntity ? origin : center
            let viewing = camera.orthographicSpan == nil ? simd_normalize(anchor-camera.position) : SIMD3<Double>(camera.forward)
            guard ConstraintDrag.visible(axis: axis,facing: viewing,previous: handles.contains { $0.axis == axis }) else { continue }
            guard let a = projection.project(anchor),let b = projection.project(anchor+vector*0.01) else { continue }
            let dx = b.x-a.x,dy = b.y-a.y,length = hypot(dx,dy)
            guard length > 0.01 else { continue }
            if !isEntity || projection.rings.isEmpty {
                placed.append(Handle(axis: axis,start: a,end: CGPoint(x: a.x+dx/length*78,y: a.y+dy/length*78)))
                continue
            }
            guard let ring = projection.rings.first(where: { $0.axis == axis }) ?? projection.rings.first else { continue }
            let candidates = [1.0,-1.0].compactMap { sign -> (CGPoint,CGPoint,Double)? in
                let direction = CGPoint(x: dx/length*sign,y: dy/length*sign)
                guard let tab = projection.tab(on: ring,direction: direction) else { return nil }
                let separation = placed.map { hypot($0.end.x-tab.end.x,$0.end.y-tab.end.y) }.min() ?? 100
                let candidate = Handle(axis: axis,start: tab.start,end: tab.end)
                let grabberDistance = projection.rings.map { distance($0.grabber,candidate) }.min() ?? 100
                let score = min(60,separation)+(area.contains(tab.end) ? 400.0 : 0)+(grabberDistance > Self.handleHitRadius ? 200 : 0)+(sign > 0 ? 80 : 0)
                return (tab.start,tab.end,score)
            }
            guard let best = candidates.max(by: { $0.2 < $1.2 }) else { continue }
            placed.append(Handle(axis: axis,start: best.0,end: best.1))
        }
        handles = placed
        quarterTurns = []
        if projection.rings.contains(where: { !$0.continuous }) {
            let toward = camera.orthographicSpan == nil ? camera.position-center : -SIMD3<Double>(camera.forward)
            for ring in projection.rings.sorted(by: { $0.axis == 1 && $1.axis != 1 }) where !ring.continuous {
                let axis = BlockAxis.allCases[ring.axis]
                rotationSenses[ring.axis] = RotationSense.counterclockwise(axis,toward: toward,previous: rotationSenses[ring.axis])
                let candidates = (0..<12).compactMap { step -> (CGPoint,Double)? in
                    let angle = ring.grabberAngle+Double(step)*Double.pi/6
                    guard let point = projection.project(ring.plane.point(at: angle,radius: 1.15)) else { return nil }
                    let rect = CGRect(x: point.x-28,y: point.y-13,width: 56,height: 26)
                    let separation = quarterTurns.map { hypot($0.point.x-point.x,$0.point.y-point.y) }.min() ?? 300
                    let moves = handles.map { distance(point,$0) }.min() ?? 300
                    return (point,(area.contains(rect) ? 1000 : 0)+min(100,separation)+min(50,moves)+(step == 0 ? 15 : 0))
                }
                guard let center = candidates.max(by: { $0.1 < $1.1 })?.0 else { continue }
                for counterclockwise in [true,false] {
                    let quarters = rotationSenses[ring.axis]*(counterclockwise ? 1 : -1)
                    quarterTurns.append(QuarterTurn(axis: axis,quarters: quarters,counterclockwise: counterclockwise,rect: CGRect(x: center.x+(counterclockwise ? -27 : 2),y: center.y-12,width: 25,height: 24)))
                }
            }
        }
        if let hoveredTurn,!quarterTurns.contains(hoveredTurn) { self.hoveredTurn = nil }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    package override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,options: [.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner: self)
        addTrackingArea(area); tracking = area
    }
    package override func mouseMoved(with event: NSEvent) {
        guard !isDragging else { return }
        let point = convert(event.locationInWindow,from: nil)
        let turn = quarter(at: point),look = lookHit(point)
        let movement = turn == nil && !look ? handle(at: point) : nil
        let next = movement?.axis ?? turn?.axis.index ?? ring(at: point)?.ring.axis
        let tip = next.map { axis in
            movement != nil ? "Move along "+["X","Y","Z"][axis]+"\nDrag the arrow along its world axis. Release for one undoable move." : "Change facing\nDrag the disc to turn the creature. Shift uses 5° steps."
        }
        toolTip = turn.map { "Turn "+$0.axis.rawValue.uppercased()+($0.counterclockwise ? " counterclockwise" : " clockwise")+" · 90°\nClick for one undoable quarter turn. The outline shows the resulting bounds. R / Shift-R turns around Y." } ?? (look ? "Look direction\nDrag the point to aim. Facing turns the whole creature; tilt changes its head angle." : tip)
        let handle = movement != nil
        if next != hoveredAxis || handle != hoveredHandle || turn != hoveredTurn || look != lookHovered { hoveredAxis = next; hoveredHandle = handle; hoveredTurn = turn; lookHovered = look; needsDisplay = true }
    }
    package override func mouseExited(with event: NSEvent) {
        toolTip = nil
        if !isDragging,hoveredAxis != nil || hoveredTurn != nil || lookHovered { hoveredAxis = nil; hoveredHandle = false; hoveredTurn = nil; lookHovered = false; needsDisplay = true }
    }
    package override func resetCursorRects() {
        for handle in handles { addCursorRect(CGRect(x: min(handle.start.x,handle.end.x)-8,y: min(handle.start.y,handle.end.y)-8,width: abs(handle.end.x-handle.start.x)+16,height: abs(handle.end.y-handle.start.y)+16),cursor: .openHand) }
        for turn in quarterTurns { addCursorRect(turn.rect,cursor: .pointingHand) }
        for ring in projection?.rings ?? [] where ring.continuous {
            addCursorRect(CGRect(x: ring.grabber.x-10,y: ring.grabber.y-10,width: 20,height: 20),cursor: .openHand)
        }
    }
    private func quarter(at point: CGPoint) -> QuarterTurn? { quarterTurns.first { $0.rect.contains(point) } }
    private func lookHit(_ point: CGPoint) -> Bool { projection?.look.map { hypot($0.point.x-point.x,$0.point.y-point.y) <= 10 } ?? false }

    private func handle(at point: CGPoint) -> Handle? {
        handles.min { distance(point,$0) < distance(point,$1) }.flatMap { distance(point,$0) <= Self.handleHitRadius ? $0 : nil }
    }
    private func distance(_ p: CGPoint,_ handle: Handle) -> CGFloat {
        let a = handle.start,b = handle.end,dx = b.x-a.x,dy = b.y-a.y
        let t = max(0.2,min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/(dx*dx+dy*dy)))
        return hypot(p.x-a.x-t*dx,p.y-a.y-t*dy)
    }
    package override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point,from: superview)
        return quarter(at: local) != nil || lookHit(local) || handle(at: local) != nil || ring(at: local) != nil ? self : nil
    }
    private func grabber(at point: CGPoint) -> GizmoProjection.Ring? {
        let nearest = projection?.rings.filter(\.continuous).min { hypot($0.grabber.x-point.x,$0.grabber.y-point.y) < hypot($1.grabber.x-point.x,$1.grabber.y-point.y) }
        return nearest.flatMap { hypot($0.grabber.x-point.x,$0.grabber.y-point.y) <= 12 ? $0 : nil }
    }
    private func ring(at point: CGPoint) -> (ring: GizmoProjection.Ring,angle: Double)? {
        if let ring = grabber(at: point) { return (ring,ring.grabberAngle) }
        var nearest: (ring: GizmoProjection.Ring,angle: Double,distance: Double)?
        for ring in projection?.rings ?? [] where ring.continuous {
            guard let hit = Self.ringPosition(point,points: ring.points),hit.distance <= 12 else { continue }
            let distance = hit.distance-(ring.axis == hoveredAxis ? 2 : 0)
            if nearest == nil || distance < nearest!.distance { nearest = (ring,hit.angle,distance) }
        }
        return nearest.map { ($0.ring,$0.angle) }
    }

    package static func ringPosition(_ point: CGPoint,points: [CGPoint]) -> (angle: Double,distance: Double)? {
        guard points.count > 1 else { return nil }
        var nearest: (angle: Double,distance: Double)?
        for i in 0..<points.count-1 {
            let a = points[i],b = points[i+1],dx = b.x-a.x,dy = b.y-a.y,length = dx*dx+dy*dy
            guard length > 0.000001 else { continue }
            let t = min(1,max(0,((point.x-a.x)*dx+(point.y-a.y)*dy)/length))
            let distance = hypot(point.x-a.x-t*dx,point.y-a.y-t*dy)
            if nearest == nil || distance < nearest!.distance {
                nearest = ((Double(i)+t)*2 * .pi/Double(points.count-1),distance)
            }
        }
        return nearest
    }

    package override func draw(_ dirtyRect: NSRect) { drawGizmo() }

    package override func mouseDown(with event: NSEvent) {
        guard acceptsTarget?(target) ?? true else { cancelGesture(); return }
        let point = convert(event.locationInWindow,from: nil)
        changed = false
        if let turn = quarter(at: point) { pressedTurn = turn; started?(); needsDisplay = true; return }
        if lookHit(point),let projection,let look = projection.look,let start = lookIntersection(point,projection: projection,plane: look.end) {
            lookDrag = LookDrag(projection: projection,look: look,start: start,angles: rotation)
            started?(); needsDisplay = true; return
        }
        if handle(at: point) == nil,let hit = ring(at: point),let projection {
            let gesture = RotationGesture(plane: hit.ring.plane,ray: projection.ray(at: point),point: SIMD2(Double(point.x),Double(point.y)),
                tangent: projection.tangent(of: hit.ring,at: hit.angle),fallbackScale: 80)
            ringDrag = RingDrag(ring: hit.ring,rotation: rotation,startAngle: hit.angle,gesture: gesture)
            hoveredAxis = hit.ring.axis; started?(); needsDisplay = true
            NSCursor.closedHand.set()
            return
        }
        guard let handle = handle(at: point),let origin,let projection else { return }
        let ray = projection.ray(at: point)
        let anchor = isEntity ? origin : projection.center
        let facing = projection.camera.orthographicSpan == nil ? projection.camera.position-anchor : -SIMD3<Double>(projection.camera.forward)
        guard let constraint = ConstraintDrag(anchor: anchor,axes: [handle.axis],facing: facing,rayOrigin: ray.origin,rayDirection: ray.direction) else { return }
        dragging = (handle,origin,constraint,projection); started?()
    }
    package override func mouseDragged(with event: NSEvent) {
        guard acceptsTarget?(target) ?? true else { cancelGesture(); return }
        let point = convert(event.locationInWindow,from: nil)
        if var drag = lookDrag,let current = lookIntersection(point,projection: drag.projection,plane: drag.look.end),let body = origin,
           var angles = EntityLook.aim(from: body,head: drag.look.origin,to: drag.look.end+current-drag.start,yaw: rotation.x) {
            let step: Double? = event.modifierFlags.contains(.shift) ? 5 : snapping ? 15 : nil
            if let step { angles = (angles/step).rounded(.toNearestOrAwayFromZero)*step }
            angles.y = max(-90,min(90,angles.y))
            if angles != drag.angles { drag.angles = angles; lookDrag = drag; changed = true; rotate?(angles); needsDisplay = true }
            return
        }
        if var drag = ringDrag,let projection {
            _ = drag.gesture.update(ray: projection.ray(at: point),point: SIMD2(Double(point.x),Double(point.y)))
            if isEntity,drag.ring.axis == 0 { drag.gesture.limit(to: (-90-drag.rotation.y)...(90-drag.rotation.y)) }
            let step: Double? = !isEntity ? 90 : event.modifierFlags.contains(.shift) ? 5 : snapping ? 15 : nil
            let amount = drag.gesture.degrees(step: step)
            guard amount.isFinite,abs(amount) < 1_000_000 else { return }
            if isEntity {
                var result = drag.rotation
                let index = drag.ring.axis == 1 ? 0 : 1
                result[index] += amount
                result.y = max(-90,min(90,result.y))
                drag.amount = result[index]-drag.rotation[index]
                if result != drag.rotation || changed { changed = true; rotate?(result) }
            } else {
                drag.amount = amount
                if amount != 0 || changed {
                    changed = true; rotateBlocks?(BlockAxis.allCases[drag.ring.axis],Int((amount/90).rounded()))
                }
            }
            ringDrag = drag; needsDisplay = true
            return
        }
        guard let drag = dragging else { return }
        let ray = drag.projection.ray(at: point)
        guard let displacement = drag.constraint.offset(origin: ray.origin,direction: ray.direction) else { return }
        let offset = max(-512,min(512,displacement[drag.handle.axis]))
        var position = drag.origin; position[drag.handle.axis] += snapping ? offset.rounded() : offset
        if position != drag.origin || changed { changed = true; translationDelta = position[drag.handle.axis]-drag.origin[drag.handle.axis]; move?(position); needsDisplay = true }
    }
    package override func mouseUp(with event: NSEvent) {
        guard acceptsTarget?(target) ?? true else { cancelGesture(); return }
        if let pressedTurn {
            self.pressedTurn = nil
            let point = convert(event.locationInWindow,from: nil)
            if pressedTurn.rect.contains(point) { rotateBlocks?(pressedTurn.axis,pressedTurn.quarters); finished?() }
            needsDisplay = true; return
        }
        guard isDragging else { return }
        mouseDragged(with: event)
        dragging = nil; ringDrag = nil; lookDrag = nil; translationDelta = nil
        if changed { finished?() }
        changed = false; needsDisplay = true; NSCursor.arrow.set()
    }

    @discardableResult package func cancelGesture() -> Bool {
        let gesture = isDragging
        let active = gesture || hoveredAxis != nil || hoveredTurn != nil || lookHovered
        dragging = nil; ringDrag = nil; pressedTurn = nil; lookDrag = nil; translationDelta = nil; changed = false; hoveredAxis = nil; hoveredHandle = false; hoveredTurn = nil; lookHovered = false; toolTip = nil
        if gesture,acceptsTarget?(target) ?? true { cancelled?() }
        if active { needsDisplay = true }
        return gesture
    }
    private func lookIntersection(_ point: CGPoint,projection: GizmoProjection,plane: SIMD3<Double>) -> SIMD3<Double>? {
        let ray = projection.ray(at: point)
        return ConstraintDrag.intersection(origin: ray.origin,direction: ray.direction,point: plane,normal: SIMD3<Double>(projection.camera.forward))
    }
}
