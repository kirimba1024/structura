import PixelUI
import Voxel
import Meshing
import AppKit

extension PlacementGizmo {
    package func drawGizmo() {
        guard let projection else { return }
        for ring in projection.rings where ringDrag == nil || ringDrag?.ring.axis == ring.axis {
            let active = ringDrag?.ring.axis == ring.axis || hoveredAxis == ring.axis
            let color = NSColor(Appearance.sceneAxes[ring.axis])
            let dimmed = hoveredAxis != nil && !active
            drawRing(ring,color: color,active: active,dimmed: dimmed)
            if active { drawScale(ring,color: color,projection: projection) }
            let angle = ringDrag.map { $0.startAngle+$0.amount*Double.pi/180 } ?? ring.grabberAngle
            if let grabber = projection.project(ring.plane.point(at: angle,radius: 1.1)) {
                let size: CGFloat = active ? 12 : 9
                let rect = CGRect(x: grabber.x-size/2,y: grabber.y-size/2,width: size,height: size)
                let square = NSBezierPath(rect: rect)
                NSColor.black.withAlphaComponent(0.85).setStroke(); square.lineWidth = 4; square.stroke()
                color.withAlphaComponent(dimmed ? 0.4 : 1).setFill(); square.fill()
                if active { NSColor.white.setStroke(); square.lineWidth = 1; square.stroke() }
            }
        }
        if let drag = ringDrag { drawAngle(drag,projection: projection) }
        else {
            drawHandles()
            if let ring = projection.rings.first(where: { $0.axis == hoveredAxis }) {
                let value = ring.continuous ? ring.label+"  "+String(format: "%.1f°",ring.grabberAngle*180/Double.pi) : ring.label+" · 90° snap"
                let point = CGPoint(x: ring.grabber.x,y: (ring.points.map(\.y).max() ?? ring.grabber.y)+8)
                drawReadout(value,at: point,color: NSColor(Appearance.sceneAxes[ring.axis]))
            }
        }
        if let center = projection.project(projection.center) {
            let rect = CGRect(x: center.x-3,y: center.y-3,width: 6,height: 6)
            NSColor.black.setFill(); NSBezierPath(rect: rect.insetBy(dx: -1,dy: -1)).fill()
            NSColor.white.withAlphaComponent(0.9).setStroke(); NSBezierPath(rect: rect).stroke()
        }
    }

    private func drawRing(_ ring: GizmoProjection.Ring,color: NSColor,active: Bool,dimmed: Bool) {
        for rear in [true,false] {
            let path = NSBezierPath()
            var previous: Int?
            for i in 0..<ring.points.count-1 where ring.rear[i] == rear {
                if previous != i-1 { path.move(to: ring.points[i]) }
                path.line(to: ring.points[i+1]); previous = i
            }
            if rear && !active { path.setLineDash([4,3],count: 2,phase: 0) }
            NSColor.black.withAlphaComponent(dimmed ? 0.25 : 0.7).setStroke()
            path.lineWidth = active ? 5 : 4; path.stroke()
            color.withAlphaComponent(dimmed ? 0.25 : rear ? 0.55 : 1).setStroke()
            path.lineWidth = active ? 2.5 : rear ? 1.25 : 2; path.stroke()
        }
    }

    private func drawScale(_ ring: GizmoProjection.Ring,color: NSColor,projection: GizmoProjection) {
        let path = NSBezierPath()
        for degrees in stride(from: 0,to: 360,by: 5) {
            let angle = Double(degrees)*Double.pi/180
            let length = degrees%90 == 0 ? 1.19 : degrees%15 == 0 ? 1.13 : 1.08
            guard let a = projection.project(ring.plane.point(at: angle,radius: 1.02)),
                  let b = projection.project(ring.plane.point(at: angle,radius: length)) else { continue }
            path.move(to: a); path.line(to: b)
        }
        NSColor.black.withAlphaComponent(0.75).setStroke(); path.lineWidth = 3; path.stroke()
        color.withAlphaComponent(0.9).setStroke(); path.lineWidth = 1; path.stroke()
        for degrees in stride(from: 0,to: 360,by: 90) {
            guard let point = projection.project(ring.plane.point(at: Double(degrees)*Double.pi/180,radius: 1.3)) else { continue }
            drawLabel("\(degrees)°",at: point,color: color)
        }
    }

    private func drawAngle(_ drag: RingDrag,projection: GizmoProjection) {
        let ring = drag.ring,color = NSColor(Appearance.sceneAxes[ring.axis]),angle = drag.amount*Double.pi/180
        let sweep = max(-2*Double.pi,min(2*Double.pi,angle))
        let arc = NSBezierPath()
        for i in 0...60 {
            guard let point = projection.project(ring.plane.point(at: drag.startAngle+sweep*Double(i)/60)) else { continue }
            if i == 0 { arc.move(to: point) } else { arc.line(to: point) }
        }
        NSColor.white.withAlphaComponent(0.9).setStroke(); arc.lineWidth = 4; arc.stroke()
        color.setStroke(); arc.lineWidth = 2; arc.stroke()
        if let center = projection.project(ring.plane.center) {
            for value in [drag.startAngle,drag.startAngle+angle] {
                guard let point = projection.project(ring.plane.point(at: value)) else { continue }
                let line = NSBezierPath(); line.move(to: center); line.line(to: point)
                color.withAlphaComponent(0.8).setStroke(); line.lineWidth = 1; line.stroke()
            }
        }
        let point = projection.project(ring.plane.point(at: drag.startAngle+angle,radius: 1.2)) ?? ring.grabber
        let delta = String(format: "%+.1f°",drag.amount)
        let value: String
        if ring.continuous {
            var absolute = drag.rotation[ring.axis == 1 ? 0 : 1]+drag.amount
            if ring.axis == 1 { absolute = atan2(sin(absolute*Double.pi/180),cos(absolute*Double.pi/180))*180/Double.pi }
            value = ring.label+"  "+String(format: "%.1f°",absolute)+"  Δ "+delta
        } else { value = ring.label+"  Δ "+delta+" · 90° snap" }
        drawReadout(value,at: point,color: color)
    }

    private func drawReadout(_ text: String,at point: CGPoint,color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font:NSFont.monospacedSystemFont(ofSize: 12,weight: .semibold),.foregroundColor:NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let x = max(bounds.minX+8,min(bounds.maxX-size.width-20,point.x+14))
        let y = max(bounds.minY+8,min(bounds.maxY-size.height-16,point.y+14))
        let rect = CGRect(x: x,y: y,width: size.width+12,height: size.height+8)
        NSColor.black.withAlphaComponent(0.9).setFill(); NSBezierPath(rect: rect).fill()
        color.setStroke(); NSBezierPath(rect: rect).stroke()
        (text as NSString).draw(at: CGPoint(x: x+6,y: y+4),withAttributes: attributes)
    }

    private func drawLabel(_ text: String,at point: CGPoint,color: NSColor) {
        let font = NSFont.monospacedSystemFont(ofSize: 10,weight: .medium)
        let size = (text as NSString).size(withAttributes: [.font:font])
        let origin = CGPoint(x: point.x-size.width/2,y: point.y-size.height/2)
        (text as NSString).draw(at: origin,withAttributes: [.font:font,.foregroundColor:color,.strokeColor:NSColor.black,.strokeWidth: -3])
    }

    private func drawHandles() {
        for handle in handles {
            let color = NSColor(Appearance.sceneAxes[handle.axis])
            let path = NSBezierPath(); path.move(to: handle.start); path.line(to: handle.end)
            NSColor.black.withAlphaComponent(0.75).setStroke(); path.lineWidth = 6; path.stroke()
            color.setStroke(); path.lineWidth = 3; path.stroke()
            let dx = handle.end.x-handle.start.x,dy = handle.end.y-handle.start.y,length = max(1,hypot(dx,dy))
            let ux = dx/length,uy = dy/length
            let tip = NSBezierPath(); tip.move(to: handle.end)
            tip.line(to: CGPoint(x: handle.end.x-ux*10-uy*5,y: handle.end.y-uy*10+ux*5))
            tip.line(to: CGPoint(x: handle.end.x-ux*10+uy*5,y: handle.end.y-uy*10-ux*5)); tip.close()
            color.setFill(); tip.fill()
            drawLabel(["X","Y","Z"][handle.axis],at: CGPoint(x: handle.end.x,y: handle.end.y-16),color: color)
        }
    }
}
