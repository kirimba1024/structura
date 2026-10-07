import AppKit
import simd

@MainActor final class PlacementGizmo: NSView {
    struct Handle {
        let axis: Int
        let start: CGPoint
        let end: CGPoint
        let pixelsPerBlock: CGFloat
    }
    var move: ((SIMD3<Double>) -> Void)?
    var finished: (() -> Void)?
    var rotate: ((SIMD2<Double>) -> Void)?
    private var rings: [(axis: Int,points: [CGPoint])] = []
    private var rotation = SIMD2<Double>.zero
    private var snapping = true
    private var rotationStep = 15.0
    private var rotating = false
    private var changed = false
    private var ringDrag: (axis: Int,start: Double,last: Double,total: Double,rotation: SIMD2<Double>)?
    private var handles: [Handle] = []
    private var origin: SIMD3<Double>?
    private var dragging: (handle: Handle,start: CGPoint,origin: SIMD3<Double>)?
    override var isOpaque: Bool { false }

    func update(camera: CameraSnapshot,selection: BlockSelection?,pose: EntityPose? = nil,rotating: Bool = false,pitch: Bool = true,blockYaw: Double = 0,snap: Bool = true) {
        guard dragging == nil,ringDrag == nil else { return }
        self.rotating = pose != nil || selection != nil; snapping = snap
        rotationStep = pose == nil ? 90 : 15
        rotation = pose.map { SIMD2($0.yaw,$0.pitch) } ?? SIMD2(blockYaw,0)
        origin = pose?.position ?? selection?.lower.vector
        guard let origin else { handles = []; rings = []; needsDisplay = true; return }
        func project(_ point: SIMD3<Double>) -> CGPoint? {
            let p = SIMD3<Float>(point-camera.position),depth = simd_dot(p,camera.forward)
            guard depth > 0.1 else { return nil }
            let x = simd_dot(p,camera.right)/(depth*CameraSnapshot.tangent*camera.aspect)
            let y = simd_dot(p,camera.up)/(depth*CameraSnapshot.tangent)
            return CGPoint(x: (CGFloat(x)+1)*bounds.width/2,y: (CGFloat(y)+1)*bounds.height/2)
        }
        let point = origin
        guard let start = project(point),bounds.insetBy(dx: -80,dy: -80).contains(start) else { handles = []; rings = []; needsDisplay = true; return }
        rings = []
        if self.rotating {
            let depth = Double(simd_dot(SIMD3<Float>(point-camera.position),camera.forward))
            let radius = max(0.05,depth*Double(CameraSnapshot.tangent)*128/max(1,bounds.height))
            let yaw = rotation.x*Double.pi/180,right = SIMD3(cos(yaw),0,sin(yaw))
            for axis in 0..<(pose != nil && pitch ? 2 : 1) {
                let a = axis == 0 ? SIMD3<Double>(1,0,0) : right
                let b = axis == 0 ? SIMD3<Double>(0,0,1) : SIMD3<Double>(0,1,0)
                let points = (0...96).compactMap { i -> CGPoint? in
                    let angle = Double(i)*Double.pi/48
                    return project(point+radius*(a*cos(angle)+b*sin(angle)))
                }
                if points.count == 97 { rings.append((axis,points)) }
            }
        }
        handles = (0..<3).compactMap { axis in
            var target = point; target[axis] += 1
            guard let projected = project(target) else { return nil }
            let dx = projected.x-start.x,dy = projected.y-start.y,length = hypot(dx,dy)
            guard length > 0.2 else { return nil }
            return Handle(axis: axis,start: start,end: CGPoint(x: start.x+dx/length*64,y: start.y+dy/length*64),pixelsPerBlock: length)
        }
        needsDisplay = true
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
        return handle(at: local) == nil && ring(at: local) == nil ? nil : self
    }
    private func ring(at point: CGPoint) -> (axis: Int,angle: Double)? {
        var nearest: (axis: Int,angle: Double,distance: Double)?
        for ring in rings {
            guard let hit = Self.ringPosition(point,points: ring.points) else { continue }
            if nearest == nil || hit.distance < nearest!.distance { nearest = (ring.axis,hit.angle,hit.distance) }
        }
        return nearest.flatMap { $0.distance <= 10 ? ($0.axis,$0.angle) : nil }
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

    override func draw(_ dirtyRect: NSRect) {
        for ring in rings {
            let path = NSBezierPath()
            for (i,point) in ring.points.enumerated() { if i == 0 { path.move(to: point) } else { path.line(to: point) } }
            NSColor.black.withAlphaComponent(0.75).setStroke(); path.lineWidth = 6; path.stroke()
            let color = NSColor(Appearance.axes[ring.axis == 0 ? 1 : 0])
            color.setStroke(); path.lineWidth = 3; path.stroke()
            if let point = ring.points.first {
                ((ring.axis == 0 ? "Yaw" : "Pitch") as NSString).draw(at: point,withAttributes: [.font:NSFont.boldSystemFont(ofSize: 12),.foregroundColor:color])
            }
        }
        for handle in handles {
            let color = NSColor(Appearance.axes[handle.axis])
            let path = NSBezierPath(); path.move(to: handle.start); path.line(to: handle.end)
            NSColor.black.withAlphaComponent(0.75).setStroke(); path.lineWidth = 7; path.stroke()
            color.setStroke(); path.lineWidth = 4; path.stroke()
            let dx = handle.end.x-handle.start.x,dy = handle.end.y-handle.start.y,length = max(1,hypot(dx,dy))
            let ux = dx/length,uy = dy/length
            let tip = NSBezierPath(); tip.move(to: handle.end)
            tip.line(to: CGPoint(x: handle.end.x-ux*12-uy*6,y: handle.end.y-uy*12+ux*6))
            tip.line(to: CGPoint(x: handle.end.x-ux*12+uy*6,y: handle.end.y-uy*12-ux*6)); tip.close()
            color.setFill(); tip.fill()
            (["X","Y","Z"][handle.axis] as NSString).draw(at: CGPoint(x: handle.end.x-4,y: handle.end.y-22),withAttributes: [.font:NSFont.boldSystemFont(ofSize: 12),.foregroundColor:color])
        }
    }
    override func mouseDown(with event: NSEvent) {
        changed = false
        let p = convert(event.locationInWindow,from: nil)
        if handle(at: p) == nil,let ring = ring(at: p) {
            ringDrag = (ring.axis,ring.angle,ring.angle,0,rotation)
            return
        }
        guard let handle = handle(at: p),let origin else { return }
        dragging = (handle,p,origin)
    }
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow,from: nil)
        if var drag = ringDrag,let shape = rings.first(where: { $0.axis == drag.axis }) {
            guard let closest = Self.ringPosition(p,points: shape.points) else { return }
            let angle = closest.angle
            var change = angle-drag.last
            if change > .pi { change -= 2 * .pi }; if change < -.pi { change += 2 * .pi }
            drag.total += change; drag.last = angle; ringDrag = drag
            var result = drag.rotation
            let amount = drag.total*180/Double.pi
            result[drag.axis] += snapping ? (amount/rotationStep).rounded()*rotationStep : amount
            if result != drag.rotation || changed { changed = true; rotate?(result) }
            return
        }
        guard let drag = dragging else { return }
        let h = drag.handle
        let dx = h.end.x-h.start.x,dy = h.end.y-h.start.y
        let offset = ((p.x-drag.start.x)*dx+(p.y-drag.start.y)*dy)/hypot(dx,dy)/h.pixelsPerBlock
        guard offset.isFinite,abs(offset) < 30_000_000 else { return }
        var position = drag.origin; position[h.axis] += snapping ? offset.rounded() : offset
        if position != drag.origin || changed { changed = true; move?(position) }
    }
    override func mouseUp(with event: NSEvent) {
        guard dragging != nil || ringDrag != nil else { return }
        mouseDragged(with: event)
        dragging = nil; ringDrag = nil
        if changed { finished?() }
        changed = false
    }
}
