import AppKit
import Meshing
import PixelUI
import Voxel
import simd

extension PlacementGizmo {
    package func drawGizmo() {
        guard let projection else { return }
        drawMoveSource(projection)
        for ring in projection.rings where ring.continuous && (ringDrag == nil || ringDrag?.ring.axis == ring.axis) {
            let active = ringDrag?.ring.axis == ring.axis || hoveredAxis == ring.axis && !hoveredHandle
            let color = NSColor(Appearance.sceneAxes[ring.axis])
            let dimmed = hoveredAxis != nil && !active
            drawRing(ring, color: color, active: active, dimmed: dimmed)
            if active { drawScale(ring, color: color, projection: projection) }

        }
        if let ring = projection.rings.first(where: \.continuous) {
            for (label, angle) in [("E", 0.0), ("S", Double.pi / 2), ("W", Double.pi), ("N", Double.pi * 1.5)] {
                if let point = projection.project(ring.plane.point(at: angle, radius: 1.15)) { drawLabel(label, at: point, color: .white) }
            }
            if let center = projection.project(ring.plane.center) {
                let direction = NSBezierPath()
                direction.move(to: center)
                direction.line(to: ring.grabber)
                NSColor.white.setStroke()
                direction.lineWidth = 2
                direction.stroke()
                drawArrow(at: ring.grabber, from: center, color: .white)
            }
        }
        if let drag = ringDrag {
            drawAngle(drag, projection: projection)
        } else {
            drawHandles()
            if !hoveredHandle, let ring = projection.rings.first(where: { $0.continuous && $0.axis == hoveredAxis }) {
                let value = ring.label + "  " + String(format: "%.1f°", ring.value)
                let point = CGPoint(x: ring.grabber.x, y: (ring.points.map(\.y).max() ?? ring.grabber.y) + 8)
                drawReadout(value, at: point, color: NSColor(Appearance.sceneAxes[ring.axis]))
            }
        }
        drawQuarterTurns(projection)
        drawLook(projection)
        if let translationDelta {
            drawReadout(String(format: "%+.0f blocks", translationDelta), at: projection.project(projection.center) ?? .zero, color: .white)
        }
        if let center = projection.project(bodyBox.map { ($0.lower + $0.upper) / 2 } ?? projection.center) {
            let rect = CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)
            NSColor.black.setFill()
            NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1)).fill()
            NSColor.white.withAlphaComponent(0.9).setStroke()
            NSBezierPath(rect: rect).stroke()
        }
    }

    private func drawMoveSource(_ projection: GizmoProjection) {
        guard let source = moveSource, let destination = bodyBox else { return }
        let path = NSBezierPath()
        for axis in 0..<3 {
            for s in [0, 1] {
                for t in [0, 1] {
                    let other = (0..<3).filter { $0 != axis }
                    var a = source.lower
                    a[other[0]] = s == 0 ? source.lower[other[0]] : source.upper[other[0]]
                    a[other[1]] = t == 0 ? source.lower[other[1]] : source.upper[other[1]]
                    var b = a
                    b[axis] = source.upper[axis]
                    if let start = projection.project(a), let end = projection.project(b) {
                        path.move(to: start)
                        path.line(to: end)
                    }
                }
            }
        }
        path.setLineDash([5, 4], count: 2, phase: 0)
        NSColor.black.withAlphaComponent(0.65).setStroke()
        path.lineWidth = 3
        path.stroke()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        path.lineWidth = 1
        path.stroke()
        let from = (source.lower + source.upper) / 2
        let to = (destination.lower + destination.upper) / 2
        if let start = projection.project(from), let end = projection.project(to), hypot(end.x - start.x, end.y - start.y) > 12 {
            let length = hypot(end.x - start.x, end.y - start.y)
            let end = CGPoint(x: end.x - (end.x - start.x) * 12 / length, y: end.y - (end.y - start.y) * 12 / length)
            let link = NSBezierPath()
            link.move(to: start)
            link.line(to: end)
            link.setLineDash([6, 4], count: 2, phase: 0)
            NSColor.black.withAlphaComponent(0.65).setStroke()
            link.lineWidth = 4
            link.stroke()
            NSColor.white.setStroke()
            link.lineWidth = 2
            link.stroke()
            drawArrow(at: end, from: start, color: .white)
        }
        if let point = projection.project(SIMD3(from.x, source.upper.y, from.z)) {
            drawLabel("Source", at: CGPoint(x: point.x, y: point.y + 12), color: .white)
        }
        if let point = projection.project(SIMD3(to.x, destination.upper.y, to.z)) {
            drawLabel("Preview", at: CGPoint(x: point.x, y: point.y + 12), color: .systemYellow)
        }
    }

    private func drawQuarterTurns(_ projection: GizmoProjection) {
        for turn in quarterTurns {
            let color = hoveredTurn == turn ? NSColor.systemYellow : NSColor(Appearance.sceneAxes[turn.axis.index])
            drawControlSymbol(turn.quarters > 0 ? .rotate : .rotateLeft, in: turn.rect, color: color)
        }
        if let rect = mirrorRect, let selectedAxis {
            drawControlSymbol(
                .mirror, in: rect,
                color: hoveredMirror ? .systemYellow : NSColor(Appearance.sceneAxes[selectedAxis.index]))
        }
        if let axis = selectedAxis, let box = bodyBox {
            let pivot = selectedPivot ?? projection.center
            var offset = pivot - (box.lower + box.upper) / 2
            offset[axis.index] = 0
            if selectedPivot != nil || simd_length_squared(offset) > 0.0001 {
                var first = pivot
                var last = pivot
                first[axis.index] = box.lower[axis.index]
                last[axis.index] = box.upper[axis.index]
                if let a = projection.project(first), let b = projection.project(last) {
                    let path = NSBezierPath()
                    path.move(to: a)
                    path.line(to: b)
                    NSColor.black.setStroke()
                    path.lineWidth = 4
                    path.stroke()
                    NSColor(Appearance.sceneAxes[axis.index]).withAlphaComponent(selectedPivot == nil ? 0.6 : 1).setStroke()
                    path.lineWidth = selectedPivot == nil ? 1 : 2
                    path.stroke()
                }
            }
        }
        guard let turn = hoveredTurn, let box = bodyBox else { return }
        let pivot = turn.pivot ?? projection.center
        let path = NSBezierPath()
        func rotated(_ p: SIMD3<Double>) -> SIMD3<Double> {
            let d = p - pivot
            let result: SIMD3<Double>
            switch turn.axis {
            case .x: result = turn.quarters > 0 ? SIMD3(d.x, -d.z, d.y) : SIMD3(d.x, d.z, -d.y)
            case .y: result = turn.quarters > 0 ? SIMD3(-d.z, d.y, d.x) : SIMD3(d.z, d.y, -d.x)
            case .z: result = turn.quarters > 0 ? SIMD3(-d.y, d.x, d.z) : SIMD3(d.y, -d.x, d.z)
            }
            return result + pivot
        }
        for axis in 0..<3 {
            for s in [0, 1] {
                for t in [0, 1] {
                    let other = (0..<3).filter { $0 != axis }
                    var a = box.lower
                    var b = box.lower
                    a[other[0]] = s == 0 ? box.lower[other[0]] : box.upper[other[0]]
                    a[other[1]] = t == 0 ? box.lower[other[1]] : box.upper[other[1]]
                    b = a
                    b[axis] = box.upper[axis]
                    if let a = projection.project(rotated(a)), let b = projection.project(rotated(b)) {
                        path.move(to: a)
                        path.line(to: b)
                    }
                }
            }
        }
        NSColor.white.withAlphaComponent(0.9).setStroke()
        path.lineWidth = 1.5
        path.setLineDash([5, 3], count: 2, phase: 0)
        path.stroke()
        drawReadout(
            turn.axis.rawValue.uppercased() + (turn.quarters > 0 ? " · +90°" : " · −90°"), at: turn.point, color: NSColor(Appearance.sceneAxes[turn.axis.index])
        )
    }

    private func drawControlSymbol(_ command: CommandIcon, in rect: CGRect, color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let artwork = command.template
        guard let symbol = artwork ?? NSImage(systemSymbolName: command.systemSymbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
            return
        }
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black
        shadow.shadowBlurRadius = 2
        shadow.set()
        let size = symbol.size
        let scale = min(18 / max(1, size.width), 18 / max(1, size.height))
        let glyph = CGRect(
            x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2, width: size.width * scale, height: size.height * scale)
        if artwork != nil, let context = NSGraphicsContext.current?.cgContext {
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            symbol.draw(in: glyph)
            context.setBlendMode(.sourceIn)
            context.setFillColor(color.cgColor)
            context.fill(glyph)
            context.endTransparencyLayer()
        } else {
            symbol.draw(in: glyph)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawLook(_ projection: GizmoProjection) {
        guard let look = projection.look else { return }
        let active = lookHovered || lookDrag != nil
        let color: NSColor = active ? .systemYellow : .white
        let rect = look.rect
        let edge = CGPoint(x: look.anchor.x < rect.midX ? rect.minX : rect.maxX, y: rect.midY)
        let leader = NSBezierPath()
        leader.move(to: look.anchor)
        leader.line(to: edge)
        NSColor.black.setStroke()
        leader.lineWidth = 3
        leader.stroke()
        NSColor.white.setStroke()
        leader.lineWidth = 1
        leader.stroke()
        NSColor(calibratedWhite: 0.08, alpha: 1).setFill()
        NSBezierPath(rect: rect).fill()
        color.setStroke()
        NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let text = lookDrag.map { String(format: "Head %.0f°", $0.angles.y) } ?? "Head tilt"
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium), .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: CGPoint(x: rect.minX + 22, y: rect.midY - size.height / 2), withAttributes: attributes)
        let x = rect.minX + 11
        let top = rect.maxY - 6
        let bottom = rect.minY + 6
        let icon = NSBezierPath()
        icon.move(to: CGPoint(x: x - 3, y: top - 3))
        icon.line(to: CGPoint(x: x, y: top))
        icon.line(to: CGPoint(x: x + 3, y: top - 3))
        icon.move(to: CGPoint(x: x, y: top))
        icon.line(to: CGPoint(x: x, y: bottom))
        icon.move(to: CGPoint(x: x - 3, y: bottom + 3))
        icon.line(to: CGPoint(x: x, y: bottom))
        icon.line(to: CGPoint(x: x + 3, y: bottom + 3))
        color.setStroke()
        icon.lineWidth = 1.5
        icon.stroke()
    }

    private func drawArrow(at end: CGPoint, from start: CGPoint, color: NSColor) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.001 else { return }
        let ux = dx / length
        let uy = dy / length
        let path = NSBezierPath()
        path.move(to: end)
        path.line(to: CGPoint(x: end.x - ux * 7 - uy * 4, y: end.y - uy * 7 + ux * 4))
        path.line(to: CGPoint(x: end.x - ux * 7 + uy * 4, y: end.y - uy * 7 - ux * 4))
        path.close()
        color.setFill()
        path.fill()
    }

    private func drawRing(_ ring: GizmoProjection.Ring, color: NSColor, active: Bool, dimmed: Bool) {
        for rear in [true, false] {
            let path = NSBezierPath()
            var previous: Int?
            for i in 0..<ring.points.count - 1 where ring.rear[i] == rear {
                if previous != i - 1 { path.move(to: ring.points[i]) }
                path.line(to: ring.points[i + 1])
                previous = i
            }
            if rear && !active { path.setLineDash([4, 3], count: 2, phase: 0) }
            NSColor.black.withAlphaComponent(dimmed ? 0.25 : 0.7).setStroke()
            path.lineWidth = active ? 5 : 4
            path.stroke()
            color.withAlphaComponent(dimmed ? 0.25 : rear ? 0.55 : 1).setStroke()
            path.lineWidth = active ? 2.5 : rear ? 1.25 : 2
            path.stroke()
        }
    }

    private func drawScale(_ ring: GizmoProjection.Ring, color: NSColor, projection: GizmoProjection) {
        let path = NSBezierPath()
        for degrees in stride(from: 0, to: 360, by: 5) {
            let angle = Double(degrees) * Double.pi / 180
            let length = degrees % 90 == 0 ? 1.19 : degrees % 15 == 0 ? 1.13 : 1.08
            guard let a = projection.project(ring.plane.point(at: angle, radius: 1.02)),
                let b = projection.project(ring.plane.point(at: angle, radius: length))
            else { continue }
            path.move(to: a)
            path.line(to: b)
        }
        NSColor.black.withAlphaComponent(0.75).setStroke()
        path.lineWidth = 3
        path.stroke()
        color.withAlphaComponent(0.9).setStroke()
        path.lineWidth = 1
        path.stroke()
        for degrees in stride(from: 0, to: 360, by: 90) {
            guard let point = projection.project(ring.plane.point(at: Double(degrees) * Double.pi / 180, radius: 1.3)) else { continue }
            drawLabel("\(degrees)°", at: point, color: color)
        }
    }

    private func drawAngle(_ drag: RingDrag, projection: GizmoProjection) {
        let ring = drag.ring
        let color = NSColor(Appearance.sceneAxes[ring.axis])
        let angle = drag.amount * Double.pi / 180
        let sweep = max(-2 * Double.pi, min(2 * Double.pi, angle))
        let arc = NSBezierPath()
        for i in 0...60 {
            guard let point = projection.project(ring.plane.point(at: drag.startAngle + sweep * Double(i) / 60)) else { continue }
            if i == 0 { arc.move(to: point) } else { arc.line(to: point) }
        }
        NSColor.white.withAlphaComponent(0.9).setStroke()
        arc.lineWidth = 4
        arc.stroke()
        color.setStroke()
        arc.lineWidth = 2
        arc.stroke()
        if let center = projection.project(ring.plane.center) {
            for value in [drag.startAngle, drag.startAngle + angle] {
                guard let point = projection.project(ring.plane.point(at: value)) else { continue }
                let line = NSBezierPath()
                line.move(to: center)
                line.line(to: point)
                color.withAlphaComponent(0.8).setStroke()
                line.lineWidth = 1
                line.stroke()
            }
        }
        let point = projection.project(ring.plane.point(at: drag.startAngle + angle, radius: 1.2)) ?? ring.grabber
        let delta = String(format: "%+.1f°", drag.amount)
        let value: String
        if ring.continuous {
            var absolute = drag.rotation[ring.axis == 1 ? 0 : 1] + drag.amount
            if ring.axis == 1 { absolute = atan2(sin(absolute * Double.pi / 180), cos(absolute * Double.pi / 180)) * 180 / Double.pi }
            value = ring.label + "  " + String(format: "%.1f°", absolute) + "  Δ " + delta
        } else {
            value = ring.label + "  Δ " + delta + " · 90° snap"
        }
        drawReadout(value, at: point, color: color)
    }

    private func drawReadout(_ text: String, at point: CGPoint, color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let x = max(bounds.minX + 8, min(bounds.maxX - size.width - 20, point.x + 14))
        let y = max(bounds.minY + 8, min(bounds.maxY - size.height - 16, point.y + 14))
        let rect = CGRect(x: x, y: y, width: size.width + 12, height: size.height + 8)
        NSColor.black.withAlphaComponent(0.9).setFill()
        NSBezierPath(rect: rect).fill()
        color.setStroke()
        NSBezierPath(rect: rect).stroke()
        (text as NSString).draw(at: CGPoint(x: x + 6, y: y + 4), withAttributes: attributes)
    }

    private func drawLabel(_ text: String, at point: CGPoint, color: NSColor, size: CGFloat = 12) {
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        for offset in [CGPoint(x: -1, y: -1), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: -1), CGPoint(x: -1, y: 1)] {
            (text as NSString).draw(
                at: CGPoint(x: origin.x + offset.x, y: origin.y + offset.y), withAttributes: [.font: font, .foregroundColor: NSColor.black])
        }
        (text as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: color])
    }

    private func drawHandles() {
        for handle in handles {
            let active = hoveredHandle && !hoveredExpansion && hoveredAxis == handle.axis
            let color = active ? NSColor.systemYellow : NSColor(Appearance.sceneAxes[handle.axis])
            let dx = handle.end.x - handle.start.x
            let dy = handle.end.y - handle.start.y
            let length = hypot(dx, dy)
            guard length > GizmoMetrics.arrowHeadLength else { continue }
            let ux = dx / length
            let uy = dy / length
            func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
                CGPoint(x: handle.start.x + ux * along - uy * across, y: handle.start.y + uy * along + ux * across)
            }
            let neck = length - GizmoMetrics.arrowHeadLength
            let shaft = GizmoMetrics.shaftWidth / 2
            let head = GizmoMetrics.arrowHeadWidth / 2
            let arrow = NSBezierPath()
            arrow.move(to: point(0, -shaft))
            arrow.line(to: point(neck, -shaft))
            arrow.line(to: point(neck, -head))
            arrow.line(to: handle.end)
            arrow.line(to: point(neck, head))
            arrow.line(to: point(neck, shaft))
            arrow.line(to: point(0, shaft))
            arrow.close()
            color.setFill()
            arrow.fill()
            NSColor(calibratedWhite: 0.08, alpha: 1).setStroke()
            arrow.lineWidth = GizmoMetrics.outlineWidth
            arrow.stroke()
            let bevel = NSBezierPath()
            bevel.move(to: point(neck, 0))
            bevel.line(to: handle.end)
            bevel.line(to: point(neck, head))
            bevel.close()
            NSColor.white.withAlphaComponent(0.3).setFill()
            bevel.fill()
        }
        for handle in handles {
            guard let point = handle.expansion else { continue }
            let selected = (hoveredExpansion && hoveredAxis == handle.axis) || isExpanding && hoveredAxis == handle.axis
            let circle = NSBezierPath(
                ovalIn: CGRect(
                    x: point.x - GizmoMetrics.expansionRadius, y: point.y - GizmoMetrics.expansionRadius, width: GizmoMetrics.expansionRadius * 2,
                    height: GizmoMetrics.expansionRadius * 2))
            (selected ? NSColor.systemYellow : NSColor(Appearance.sceneAxes[handle.axis])).setFill()
            circle.fill()
            NSColor(calibratedWhite: 0.08, alpha: 1).setStroke()
            circle.lineWidth = GizmoMetrics.outlineWidth * 2
            circle.stroke()
            NSColor.white.withAlphaComponent(0.5).setFill()
            NSBezierPath(ovalIn: CGRect(x: point.x - 3, y: point.y + 1, width: 4, height: 4)).fill()
        }
    }
}
