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
    package var move: ((SIMD3<Double>) -> Void)?
    package var started: (() -> Void)?
    package var finished: (() -> Void)?
    package var rotate: ((SIMD2<Double>) -> Void)?
    package var rotateBlocks: ((BlockAxis,Int) -> Void)?
    package var acceptsTarget: ((Target?) -> Bool)?
    package private(set) var projection: GizmoProjection?
    package private(set) var handles: [Handle] = []
    package private(set) var hoveredAxis: Int?
    package private(set) var hoveredHandle = false
    package private(set) var ringDrag: RingDrag?
    private var rotation = SIMD2<Double>.zero
    private var snapping = true
    private var isEntity = false
    private var changed = false
    private var origin: SIMD3<Double>?
    private var dragging: (handle: Handle,start: CGPoint,origin: SIMD3<Double>)?
    private var tracking: NSTrackingArea?
    private var target: Target?
    private var bodyBox: OutlineBox?
    private struct LayoutKey: Equatable {
        let position: SIMD3<Double>
        let forward: SIMD3<Float>
        let aspect: Float
        let span: Float?
        let bounds: CGRect
        let selection: BlockSelection?
        let pose: EntityPose?
        let pitch: Bool
        let snap: Bool
        let pivot: SIMD3<Double>?
        let box: OutlineBox?
        let axes: Set<BlockAxis>
        let controls: CGRect?
    }
    private var layoutKey: LayoutKey?
    package var isDragging: Bool { dragging != nil || ringDrag != nil }
    package override var isOpaque: Bool { false }

    package func update(camera: CameraSnapshot,selection: BlockSelection?,pose: EntityPose? = nil,pitch: Bool = true,snap: Bool = true,pivot: SIMD3<Double>? = nil,box: OutlineBox? = nil,target: Target? = nil,rotationAxes: Set<BlockAxis> = Set(BlockAxis.allCases),controlBounds: CGRect? = nil) {
        if self.target != target { cancelGesture(); self.target = target; layoutKey = nil }
        guard dragging == nil,ringDrag == nil else { return }
        let key = LayoutKey(position: camera.position,forward: camera.forward,aspect: camera.aspect,span: camera.orthographicSpan,bounds: bounds,
            selection: selection,pose: pose,pitch: pitch,snap: snap,pivot: pivot,box: box,axes: rotationAxes,controls: controlBounds)
        guard layoutKey != key else { return }
        layoutKey = key
        snapping = snap; isEntity = pose != nil
        rotation = pose.map { SIMD2($0.yaw,$0.pitch) } ?? .zero
        origin = pose?.position ?? selection?.lower.vector
        bodyBox = box ?? selection.map { OutlineBox($0) }
        guard let origin else {
            if projection != nil || !handles.isEmpty || hoveredAxis != nil {
                projection = nil; handles = []; hoveredAxis = nil; needsDisplay = true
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
        projection = GizmoProjection(camera: camera,bounds: bounds,center: center,extent: extent,pose: pose,pitch: pitch,axes: rotationAxes)
        guard let projection else { handles = []; needsDisplay = true; return }
        if !projection.rings.contains(where: { $0.axis == hoveredAxis }) { hoveredAxis = nil }
        let movement = GizmoProjection(camera: camera,bounds: bounds,center: center,extent: extent,pose: nil,pitch: true)
        let area = (controlBounds ?? bounds).insetBy(dx: 12,dy: 12)
        var placed: [Handle] = []
        for axis in 0..<3 {
            var vector = SIMD3<Double>.zero; vector[axis] = 1
            guard let ring = projection.rings.first(where: { $0.axis == axis }) ?? projection.rings.first ?? movement?.rings.first(where: { $0.axis == axis }),
                  let a = projection.project(origin),let b = projection.project(origin+vector*0.01) else { continue }
            let dx = b.x-a.x,dy = b.y-a.y,length = hypot(dx,dy)
            guard length > 0.01 else { continue }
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
        guard ringDrag == nil,dragging == nil else { return }
        let point = convert(event.locationInWindow,from: nil)
        let next = handle(at: point)?.axis ?? ring(at: point)?.ring.axis
        let tip = next.map { axis in
            handle(at: point) != nil ? "Move along "+["X","Y","Z"][axis]+"\nDrag along this tab. The object follows the same direction on screen, along its world axis. Release for one undoable move." : "Rotate around "+["X","Y","Z"][axis]+"\nDrag the ring to turn the selection. Blocks snap to quarter turns; Shift gives entities finer angular steps."
        }
        if toolTip != tip { toolTip = tip }
        let handle = handle(at: point) != nil
        if next != hoveredAxis || handle != hoveredHandle { hoveredAxis = next; hoveredHandle = handle; needsDisplay = true }
    }
    package override func mouseExited(with event: NSEvent) {
        toolTip = nil
        if ringDrag == nil,hoveredAxis != nil { hoveredAxis = nil; hoveredHandle = false; needsDisplay = true }
    }
    package override func resetCursorRects() {
        for handle in handles { addCursorRect(CGRect(x: min(handle.start.x,handle.end.x)-8,y: min(handle.start.y,handle.end.y)-8,width: abs(handle.end.x-handle.start.x)+16,height: abs(handle.end.y-handle.start.y)+16),cursor: .openHand) }
        for ring in projection?.rings ?? [] {
            addCursorRect(CGRect(x: ring.grabber.x-10,y: ring.grabber.y-10,width: 20,height: 20),cursor: .openHand)
        }
    }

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
        if handle(at: local) != nil || grabber(at: local) != nil { return self }
        if let projection,let bodyBox {
            let ray = projection.ray(at: local)
            if ray.distance(to: bodyBox.lower,bodyBox.upper) != nil { return nil }
        }
        return handle(at: local) != nil || grabber(at: local) != nil || ring(at: local) != nil ? self : nil
    }
    private func grabber(at point: CGPoint) -> GizmoProjection.Ring? {
        let nearest = projection?.rings.min { hypot($0.grabber.x-point.x,$0.grabber.y-point.y) < hypot($1.grabber.x-point.x,$1.grabber.y-point.y) }
        return nearest.flatMap { hypot($0.grabber.x-point.x,$0.grabber.y-point.y) <= 12 ? $0 : nil }
    }
    private func ring(at point: CGPoint) -> (ring: GizmoProjection.Ring,angle: Double)? {
        if let ring = grabber(at: point) { return (ring,ring.grabberAngle) }
        var nearest: (ring: GizmoProjection.Ring,angle: Double,distance: Double)?
        for ring in projection?.rings ?? [] {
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
        if handle(at: point) == nil,let hit = ring(at: point),let projection {
            let gesture = RotationGesture(plane: hit.ring.plane,ray: projection.ray(at: point),point: SIMD2(Double(point.x),Double(point.y)),
                tangent: projection.tangent(of: hit.ring,at: hit.angle),fallbackScale: 80)
            ringDrag = RingDrag(ring: hit.ring,rotation: rotation,startAngle: hit.angle,gesture: gesture)
            hoveredAxis = hit.ring.axis; started?(); needsDisplay = true
            NSCursor.closedHand.set()
            return
        }
        guard let handle = handle(at: point),let origin else { return }
        dragging = (handle,point,origin); started?()
    }
    package override func mouseDragged(with event: NSEvent) {
        guard acceptsTarget?(target) ?? true else { cancelGesture(); return }
        let point = convert(event.locationInWindow,from: nil)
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
        guard let drag = dragging,let projection,
              let offset = projection.translation(axis: drag.handle.axis,origin: drag.origin,displacement: CGPoint(x: point.x-drag.start.x,y: point.y-drag.start.y)) else { return }
        guard offset.isFinite,abs(offset) < CGFloat(WorldLimits.horizontal.upperBound) else { return }
        var position = drag.origin; position[drag.handle.axis] += snapping ? offset.rounded() : offset
        if position != drag.origin || changed { changed = true; move?(position) }
    }
    package override func mouseUp(with event: NSEvent) {
        guard dragging != nil || ringDrag != nil else { return }
        mouseDragged(with: event)
        dragging = nil; ringDrag = nil
        if changed { finished?() }
        changed = false; needsDisplay = true; NSCursor.arrow.set()
    }

    package func cancelGesture() {
        let active = dragging != nil || ringDrag != nil || hoveredAxis != nil
        dragging = nil; ringDrag = nil; changed = false; hoveredAxis = nil; hoveredHandle = false; toolTip = nil
        if active { needsDisplay = true }
    }
}
