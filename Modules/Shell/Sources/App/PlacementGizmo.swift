import Voxel
import Meshing
import MapsCore
import Minecraft
import Rendering
import WorldModel
import AppKit
import simd

@MainActor final class PlacementGizmo: NSView {
    struct Target: Equatable {
        let document: ObjectIdentifier
        let selection: UInt64
        let player: String?
    }
    struct Handle {
        let axis: Int
        let start: CGPoint
        let end: CGPoint
        let pixelsPerBlock: CGFloat
    }
    struct RingDrag {
        let ring: GizmoProjection.Ring
        let rotation: SIMD2<Double>
        let startAngle: Double
        var gesture: RotationGesture
        var amount = 0.0
    }
    var move: ((SIMD3<Double>) -> Void)?
    var started: (() -> Void)?
    var finished: (() -> Void)?
    var rotate: ((SIMD2<Double>) -> Void)?
    var rotateBlocks: ((BlockAxis,Int) -> Void)?
    var acceptsTarget: ((Target?) -> Bool)?
    private(set) var projection: GizmoProjection?
    private(set) var handles: [Handle] = []
    private(set) var hoveredAxis: Int?
    private(set) var ringDrag: RingDrag?
    private var rotation = SIMD2<Double>.zero
    private var snapping = true
    private var isEntity = false
    private var changed = false
    private var origin: SIMD3<Double>?
    private var dragging: (handle: Handle,start: CGPoint,origin: SIMD3<Double>)?
    private var tracking: NSTrackingArea?
    private var target: Target?
    private var bodyBox: OutlineBox?
    var isDragging: Bool { dragging != nil || ringDrag != nil }
    override var isOpaque: Bool { false }

    func update(camera: CameraSnapshot,selection: BlockSelection?,pose: EntityPose? = nil,pitch: Bool = true,snap: Bool = true,pivot: SIMD3<Double>? = nil,box: OutlineBox? = nil,target: Target? = nil) {
        if self.target != target { cancelGesture(); self.target = target }
        guard dragging == nil,ringDrag == nil else { return }
        snapping = snap; isEntity = pose != nil
        rotation = pose.map { SIMD2($0.yaw,$0.pitch) } ?? .zero
        origin = pose?.position ?? selection?.lower.vector
        bodyBox = box ?? selection.map { OutlineBox($0) }
        guard let origin else { projection = nil; handles = []; hoveredAxis = nil; needsDisplay = true; return }
        let center: SIMD3<Double>
        let extent: Double
        if let pose {
            center = box.map { ($0.lower+$0.upper)/2 } ?? pose.position+SIMD3(0,0.6,0)
            extent = box.map { simd_length($0.upper-$0.lower)/2 } ?? 0.8
        } else if let selection {
            center = pivot ?? selection.lower.vector+GridRotation.identity.pivot(size: selection.dimensions)
            extent = simd_length(SIMD3<Double>(selection.dimensions))/2
        } else { center = origin; extent = 0 }
        projection = GizmoProjection(camera: camera,bounds: bounds,center: center,extent: extent,pose: pose,pitch: pitch)
        guard let projection,let start = projection.project(origin) else { handles = []; needsDisplay = true; return }
        let unit = camera.orthographicSpan.map { Double($0)/bounds.height }
            ?? Double(simd_dot(SIMD3<Float>(origin-camera.position),camera.forward))*Double(CameraSnapshot.tangent)*2/bounds.height
        handles = (0..<3).compactMap { axis in
            var target = origin; target[axis] += max(0.01,unit)
            guard let projected = projection.project(target) else { return nil }
            let dx = projected.x-start.x,dy = projected.y-start.y,length = hypot(dx,dy)
            guard length > 0.05 else { return nil }
            return Handle(axis: axis,start: start,end: CGPoint(x: start.x+dx/length*64,y: start.y+dy/length*64),pixelsPerBlock: length/max(0.01,unit))
        }
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,options: [.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseMoved(with event: NSEvent) {
        guard ringDrag == nil,dragging == nil else { return }
        let point = convert(event.locationInWindow,from: nil)
        let next = ring(at: point)?.ring.axis
        if next != hoveredAxis { hoveredAxis = next; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) {
        if ringDrag == nil { hoveredAxis = nil; needsDisplay = true }
    }
    override func resetCursorRects() {
        for ring in projection?.rings ?? [] {
            addCursorRect(CGRect(x: ring.grabber.x-10,y: ring.grabber.y-10,width: 20,height: 20),cursor: .openHand)
        }
    }

    private func handle(at point: CGPoint) -> Handle? {
        handles.min { distance(point,$0) < distance(point,$1) }.flatMap { distance(point,$0) <= 9 ? $0 : nil }
    }
    private func distance(_ p: CGPoint,_ handle: Handle) -> CGFloat {
        let a = handle.start,b = handle.end,dx = b.x-a.x,dy = b.y-a.y
        let t = max(0.2,min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/(dx*dx+dy*dy)))
        return hypot(p.x-a.x-t*dx,p.y-a.y-t*dy)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point,from: superview)
        if grabber(at: local) == nil,let projection,let bodyBox {
            let ray = projection.ray(at: local)
            let tip = handles.contains { hypot($0.end.x-local.x,$0.end.y-local.y) <= 10 }
            if !tip,ray.distance(to: bodyBox.lower,bodyBox.upper) != nil { return nil }
        }
        return handle(at: local) == nil && ring(at: local) == nil ? nil : self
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

    static func ringPosition(_ point: CGPoint,points: [CGPoint]) -> (angle: Double,distance: Double)? {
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

    override func draw(_ dirtyRect: NSRect) { drawGizmo() }

    override func mouseDown(with event: NSEvent) {
        guard acceptsTarget?(target) ?? true else { cancelGesture(); return }
        let point = convert(event.locationInWindow,from: nil)
        changed = false
        if grabber(at: point) != nil || handle(at: point) == nil,let hit = ring(at: point),let projection {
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
    override func mouseDragged(with event: NSEvent) {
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
        guard let drag = dragging else { return }
        let h = drag.handle,dx = h.end.x-h.start.x,dy = h.end.y-h.start.y
        let offset = ((point.x-drag.start.x)*dx+(point.y-drag.start.y)*dy)/hypot(dx,dy)/h.pixelsPerBlock
        guard offset.isFinite,abs(offset) < CGFloat(WorldLimits.horizontal.upperBound) else { return }
        var position = drag.origin; position[h.axis] += snapping ? offset.rounded() : offset
        if position != drag.origin || changed { changed = true; move?(position) }
    }
    override func mouseUp(with event: NSEvent) {
        guard dragging != nil || ringDrag != nil else { return }
        mouseDragged(with: event)
        dragging = nil; ringDrag = nil
        if changed { finished?() }
        changed = false; needsDisplay = true; NSCursor.arrow.set()
    }

    func cancelGesture() {
        dragging = nil; ringDrag = nil; changed = false; hoveredAxis = nil; needsDisplay = true
    }
}
