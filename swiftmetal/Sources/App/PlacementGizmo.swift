import AppKit
import simd

@MainActor final class PlacementGizmo: NSView {
    struct Handle {
        let axis: Int
        let start: CGPoint
        let end: CGPoint
        let pixelsPerBlock: CGFloat
    }
    var move: ((BlockPosition) -> Void)?
    private var handles: [Handle] = []
    private var origin: BlockPosition?
    private var dragging: (handle: Handle,start: CGPoint,origin: BlockPosition)?
    override var isOpaque: Bool { false }

    func update(camera: CameraSnapshot,selection: BlockSelection?) {
        guard dragging == nil else { return }
        guard selection != nil || origin != nil else { return }
        origin = selection?.lower
        guard let origin else { handles = []; needsDisplay = true; return }
        func project(_ point: SIMD3<Double>) -> CGPoint? {
            let p = SIMD3<Float>(point-camera.position),depth = simd_dot(p,camera.forward)
            guard depth > 0.1 else { return nil }
            let x = simd_dot(p,camera.right)/(depth*CameraSnapshot.tangent*camera.aspect)
            let y = simd_dot(p,camera.up)/(depth*CameraSnapshot.tangent)
            return CGPoint(x: (CGFloat(x)+1)*bounds.width/2,y: (CGFloat(y)+1)*bounds.height/2)
        }
        let point = origin.vector
        guard let start = project(point),bounds.insetBy(dx: -80,dy: -80).contains(start) else { handles = []; needsDisplay = true; return }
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
        return handle(at: local) == nil ? nil : self
    }
    override func draw(_ dirtyRect: NSRect) {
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
        let p = convert(event.locationInWindow,from: nil)
        guard let handle = handle(at: p),let origin else { return }
        dragging = (handle,p,origin)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag = dragging else { return }
        let p = convert(event.locationInWindow,from: nil),h = drag.handle
        let dx = h.end.x-h.start.x,dy = h.end.y-h.start.y
        let offset = ((p.x-drag.start.x)*dx+(p.y-drag.start.y)*dy)/hypot(dx,dy)/h.pixelsPerBlock
        guard offset.isFinite,abs(offset) < 30_000_000 else { return }
        var v = [drag.origin.x,drag.origin.y,drag.origin.z]; v[h.axis] += Int(offset.rounded())
        move?(BlockPosition(x: v[0],y: v[1],z: v[2]))
    }
    override func mouseUp(with event: NSEvent) { dragging = nil }
}
