import AppKit
import Document
import Meshing
import Rendering
import Voxel
import WorldModel
import simd

@MainActor package final class SelectionBoundsHandles: NSView {
    package struct Handle {
        package let grip: SelectionResize.Grip
        package let point: CGPoint
        package let position: SIMD3<Double>
        package let vectors: [Int: SIMD2<Double>]
        package let edge: (CGPoint, CGPoint)?
    }
    private struct Layout: Equatable {
        let camera: CameraSnapshot
        let bounds: CGRect
        let controls: CGRect
        let exclusions: [CGRect]
        let a: BlockPosition
        let b: BlockPosition
        let height: ClosedRange<Int>
        let structure: StructureBoundsSnapshot?
        let trimming: Bool
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.camera.position == rhs.camera.position && lhs.camera.forward == rhs.camera.forward && lhs.camera.aspect == rhs.camera.aspect
                && lhs.camera.orthographicSpan == rhs.camera.orthographicSpan && lhs.bounds == rhs.bounds && lhs.controls == rhs.controls
                && lhs.exclusions == rhs.exclusions && lhs.a == rhs.a && lhs.b == rhs.b && lhs.height == rhs.height
                && lhs.structure == rhs.structure && lhs.trimming == rhs.trimming
        }
    }
    private struct Drag {
        let model: SelectionResize
        let point: CGPoint
        let vectors: [Int: SIMD2<Double>]
        let constraint: ConstraintDrag?
        let camera: CameraSnapshot
        var offset = SIMD3<Int>.zero
    }
    package var acceptsSelection: ((PlacementGizmo.Target?, BlockPosition, BlockPosition) -> Bool)?
    package var resized: ((BlockPosition, BlockPosition) -> Void)?
    package var edgeSelected: ((BlockAxis, SIMD3<Double>) -> Void)?
    package var started: (() -> Void)?
    package var blocksHit: ((CGPoint) -> Bool)?
    package var blocksEdgeHit: ((CGPoint) -> Bool)?
    package var allowsStructureTrim: (() -> Bool)?
    package private(set) var handles: [Handle] = []
    package private(set) var active: SelectionResize.Grip?
    private var hovered: SelectionResize.Grip?
    private var activeVectors: [Int: SIMD2<Double>] = [:]
    private var layout: Layout?
    private var drag: Drag?
    private var tracking: NSTrackingArea?
    private var target: PlacementGizmo.Target?
    package var isDragging: Bool { drag != nil }
    package var controlRects: [CGRect] { handles.map { CGRect(x: $0.point.x - 10, y: $0.point.y - 10, width: 20, height: 20) } }
    package override var isOpaque: Bool { false }

    package func update(
        camera: CameraSnapshot, a: BlockPosition?, b: BlockPosition?, enabled: Bool, controlBounds: CGRect? = nil, excluding: [CGRect] = [],
        target: PlacementGizmo.Target? = nil, height: ClosedRange<Int> = -2048...2047,
        structure: StructureBoundsSnapshot? = nil, trimming: Bool = false
    ) {
        if self.target != target {
            if !committing { cancelGesture() }
            self.target = target
        }
        guard enabled, let a, let b else {
            if layout != nil {
                cancelGesture()
                layout = nil
                handles = []
                active = nil
                needsDisplay = true
            }
            return
        }
        if let drag {
            if drag.model.a != a || drag.model.b != b {
                cancelGesture()
                active = nil
            } else {
                return
            }
        }
        let next = Layout(
            camera: camera, bounds: bounds, controls: controlBounds ?? bounds, exclusions: excluding, a: a, b: b, height: height, structure: structure,
            trimming: trimming)
        guard layout != next else { return }
        if let layout, layout.a != a || layout.b != b, !committing { active = nil }
        committing = false
        layout = next
        let selection = BlockSelection(a, b)
        let low = selection.lower.vector
        let high = selection.upper.vector + 1
        let center = (low + high) / 2
        if structure != nil {
            handles = structureHandles(low: low, high: high, center: center, layout: next)
        } else {
            handles = selectionHandles(low: low, high: high, center: center, layout: next)
        }
        if let handle = handles.first(where: { $0.grip == active }) { activeVectors = handle.vectors }
        needsDisplay = true
    }

    private func selectionHandles(low: SIMD3<Double>, high: SIMD3<Double>, center: SIMD3<Double>, layout: Layout) -> [Handle] {
        let camera = layout.camera
        return SelectionResize.Grip.all.compactMap { grip in
            var position = center
            for axis in grip.axes { position[axis] = grip.sides[axis] < 0 ? low[axis] : high[axis] }
            let toward = camera.orthographicSpan == nil ? camera.position - position : -SIMD3<Double>(camera.forward)
            guard grip.axes.contains(where: { toward[$0] * Double(grip.sides[$0]) > 0.001 }), let point = project(position),
                layout.controls.insetBy(dx: 8, dy: 8).contains(point),
                !layout.exclusions.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(point) })
            else { return nil }
            var vectors: [Int: SIMD2<Double>] = [:]
            for axis in grip.axes {
                var unit = SIMD3<Double>.zero
                unit[axis] = 1
                let direction = camera.orthographicSpan == nil ? simd_normalize(position - camera.position) : SIMD3<Double>(camera.forward)
                guard ConstraintDrag.visible(axis: axis, facing: direction, previous: handles.contains { $0.grip == grip && $0.vectors[axis] != nil }),
                    let end = project(position + unit)
                else { continue }
                let vector = SIMD2(Double(end.x - point.x), Double(end.y - point.y))
                if simd_length(vector) >= 0.2 { vectors[axis] = vector }
            }
            guard !vectors.isEmpty else { return nil }
            if vectors.count > 2 {
                let pairs = [(0, 1), (0, 2), (1, 2)].filter { vectors[$0.0] != nil && vectors[$0.1] != nil }
                if let best = pairs.max(by: { area(vectors[$0.0]!, vectors[$0.1]!) < area(vectors[$1.0]!, vectors[$1.1]!) }) {
                    vectors = vectors.filter { $0.key == best.0 || $0.key == best.1 }
                }
            }
            if vectors.count == 2 {
                let axes = vectors.keys.sorted()
                let u = vectors[axes[0]]!
                let v = vectors[axes[1]]!
                if area(u, v) < 0.2 { vectors.removeValue(forKey: simd_length(u) < simd_length(v) ? axes[0] : axes[1]) }
            }
            var edge: (CGPoint, CGPoint)?
            if grip.axes.count == 2, let axis = (0..<3).first(where: { grip.sides[$0] == 0 }) {
                var start = position
                var end = position
                start[axis] = low[axis]
                end[axis] = high[axis]
                if let a = project(start), let b = project(end) { edge = (a, b) }
            }
            return Handle(grip: grip, point: point, position: position, vectors: vectors, edge: edge)
        }
    }

    private func structureHandles(low: SIMD3<Double>, high: SIMD3<Double>, center: SIMD3<Double>, layout: Layout) -> [Handle] {
        let available = layout.controls.insetBy(dx: 10, dy: 10)
        guard !available.isEmpty, let middle = project(center) else { return [] }
        let corners = (0..<8).compactMap { i in
            project(SIMD3(i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z))
        }
        let camera = layout.camera
        let depth = simd_dot(center - camera.position, SIMD3<Double>(camera.forward))
        let span = camera.orthographicSpan.map(Double.init) ?? 2 * depth * Double(CameraSnapshot.tangent)
        let screenScale = max(4, Double(bounds.height) / span)
        let facing = camera.orthographicSpan == nil ? center - camera.position : SIMD3<Double>(camera.forward)
        var placed: [Handle] = []
        for grip in SelectionResize.Grip.all where grip.axes.count == 1 {
            guard let axis = grip.axes.first else { continue }
            let side = grip.sides[axis]
            var position = center
            position[axis] = side < 0 ? low[axis] : high[axis]
            let anchor = project(position)
            let point = anchor ?? middle
            var unit = SIMD3<Double>.zero
            unit[axis] = 1
            let vector: SIMD2<Double>
            if ConstraintDrag.visible(axis: axis, facing: facing), let anchor, let end = project(position - unit * Double(side)),
                let delta = screenOffset(from: end, to: anchor, signed: side)
            {
                vector = delta
            } else if ConstraintDrag.visible(axis: axis, facing: facing), let end = project(center + unit),
                let delta = screenOffset(from: middle, to: end)
            {
                vector = delta
            } else {
                vector = simd_normalize(SIMD2(1, 1)) * screenScale
            }
            let direction = simd_normalize(vector) * Double(side)
            let reach = corners.map { simd_dot(SIMD2(Double($0.x - point.x), Double($0.y - point.y)), direction) }.max() ?? 0
            let tip = direction * (max(0, reach) + 18)
            let cross = SIMD2(-direction.y, direction.x)
            for shift in [tip, .zero] + [24, -24, 48, -48, 72, -72, 96, -96].map({ tip + cross * $0 }) {
                let candidate = CGPoint(
                    x: min(available.maxX, max(available.minX, point.x + shift.x)), y: min(available.maxY, max(available.minY, point.y + shift.y)))
                if layout.exclusions.contains(where: { $0.insetBy(dx: -10, dy: -10).contains(candidate) })
                    || placed.contains(where: { hypot($0.point.x - candidate.x, $0.point.y - candidate.y) < 22 })
                {
                    continue
                }
                placed.append(Handle(grip: grip, point: candidate, position: position, vectors: [axis: vector], edge: nil))
                break
            }
        }
        return placed
    }

    private func screenOffset(from start: CGPoint, to end: CGPoint, signed side: Int = 1) -> SIMD2<Double>? {
        let delta = SIMD2(Double(end.x - start.x), Double(end.y - start.y)) * Double(side)
        return simd_length(delta) >= 0.2 ? delta : nil
    }

    private var committing = false
    private func area(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { abs(a.x * b.y - a.y * b.x) / max(0.0001, simd_length(a) * simd_length(b)) }
    private func project(_ point: SIMD3<Double>) -> CGPoint? {
        guard let layout, let p = layout.camera.project(point), p.x.isFinite, p.y.isFinite else { return nil }
        return CGPoint(x: (Double(p.x) + 1) * bounds.width / 2, y: (Double(p.y) + 1) * bounds.height / 2)
    }
    package func handle(at point: CGPoint) -> Handle? {
        guard blocksHit?(point) != true, layout?.exclusions.contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) }) != true else { return nil }
        let radius: CGFloat = layout?.structure == nil ? 8 : 10
        if let direct = handles.filter({ $0.edge == nil && hypot($0.point.x - point.x, $0.point.y - point.y) <= radius })
            .min(by: { hypot($0.point.x - point.x, $0.point.y - point.y) < hypot($1.point.x - point.x, $1.point.y - point.y) })
        {
            return direct
        }
        guard blocksEdgeHit?(point) != true else { return nil }
        return handles.filter { edgeDistance(point, $0) <= 5 }.min { edgeDistance(point, $0) < edgeDistance(point, $1) }
    }
    private func edgeDistance(_ point: CGPoint, _ handle: Handle) -> Double {
        guard let (a, b) = handle.edge else { return .infinity }
        let u = SIMD2(Double(b.x - a.x), Double(b.y - a.y))
        let v = SIMD2(Double(point.x - a.x), Double(point.y - a.y))
        let length = simd_length_squared(u)
        guard length > 1 else { return .infinity }
        let t = max(0, min(1, simd_dot(u, v) / length))
        return simd_length(v - u * t)
    }
    package override func hitTest(_ point: NSPoint) -> NSView? { handle(at: convert(point, from: superview)) == nil ? nil : self }
    package override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(tracking)
        self.tracking = tracking
    }
    package override func mouseMoved(with event: NSEvent) {
        guard drag == nil else { return }
        let next = handle(at: convert(event.locationInWindow, from: nil))?.grip
        if next != hovered {
            hovered = next
            needsDisplay = true
        }
        let hint: String?
        if layout?.structure != nil, let next, let axis = next.axes.first {
            let face = (next.sides[axis] < 0 ? "−" : "+") + BlockAxis.allCases[axis].rawValue
            hint = "Resize \(face) face\nDrag by whole blocks. Click, then use arrows. Red areas need Apply. Esc cancels."
        } else {
            hint =
                next == nil
                ? nil
                : next?.axes.count == 2
                    ? "Selection edge\nClick the line to choose a rotation axis. Drag to resize; the white square keeps resize and arrow-key control."
                    : "Resize selection only\nDrag by blocks. Click, then use arrow keys; Shift moves 10 blocks. Page Up/Down adjusts height. Esc cancels."
        }
        if toolTip != hint { toolTip = hint }
    }
    package override func mouseExited(with event: NSEvent) {
        if hovered != nil {
            hovered = nil
            toolTip = nil
            needsDisplay = true
        }
    }
    package override func mouseDown(with event: NSEvent) {
        guard let layout, acceptsSelection?(target, layout.a, layout.b) != false, let handle = handle(at: convert(event.locationInWindow, from: nil)) else {
            return
        }
        active = handle.grip
        activeVectors = handle.vectors
        let point = convert(event.locationInWindow, from: nil)
        let ray = ray(at: point, camera: layout.camera)
        let facing = layout.camera.orthographicSpan == nil ? layout.camera.position - handle.position : -SIMD3<Double>(layout.camera.forward)
        var anchor = handle.position
        if handle.edge != nil, let axis = (0..<3).first(where: { handle.grip.sides[$0] == 0 }),
            let edge = ConstraintDrag(anchor: anchor, axes: [axis], facing: facing, rayOrigin: ray.origin, rayDirection: ray.direction)
        {
            anchor[axis] = edge.grabbed[axis]
        }
        let constraint =
            layout.structure == nil
            ? ConstraintDrag(anchor: anchor, axes: handle.vectors.keys.sorted(), facing: facing, rayOrigin: ray.origin, rayDirection: ray.direction)
            : nil
        guard constraint != nil || layout.structure != nil else { return }
        drag = Drag(
            model: SelectionResize(a: layout.a, b: layout.b, grip: handle.grip, height: layout.height), point: point, vectors: handle.vectors,
            constraint: constraint, camera: layout.camera)
        started?()
        window?.makeFirstResponder(superview)
        needsDisplay = true
    }
    package override func mouseDragged(with event: NSEvent) {
        guard var drag, acceptsSelection?(target, drag.model.a, drag.model.b) != false else {
            cancelGesture()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let values: SIMD3<Double>
        if let constraint = drag.constraint {
            let ray = ray(at: point, camera: drag.camera)
            guard let value = constraint.offset(origin: ray.origin, direction: ray.direction) else { return }
            values = value
        } else {
            let travel = SIMD2(Double(point.x - drag.point.x), Double(point.y - drag.point.y))
            var value = SIMD3<Double>.zero
            for (axis, vector) in drag.vectors { value[axis] = simd_dot(travel, vector) / simd_length_squared(vector) }
            values = value
        }
        var offset = SIMD3<Int>.zero
        for axis in drag.vectors.keys where values[axis].isFinite { offset[axis] = Int(max(-512, min(512, values[axis])).rounded()) }
        if offset != drag.offset {
            let candidate = resized(drag.model, by: offset)
            if layout?.structure != nil, (try? BlockSelection(candidate.a, candidate.b).validateDocument()) == nil { return }
            drag.offset = offset
            self.drag = drag
            needsDisplay = true
        }
    }
    package override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        mouseDragged(with: event)
        guard let drag else { return }
        self.drag = nil
        let result = resized(drag.model, by: drag.offset)
        if result.a == drag.model.a, result.b == drag.model.b,
            hypot(convert(event.locationInWindow, from: nil).x - drag.point.x, convert(event.locationInWindow, from: nil).y - drag.point.y) < 3,
            let handle = handles.first(where: { $0.grip == active }), handle.edge != nil,
            hypot(handle.point.x - drag.point.x, handle.point.y - drag.point.y) > 8,
            let axis = (0..<3).first(where: { handle.grip.sides[$0] == 0 })
        {
            active = nil
            edgeSelected?(BlockAxis.allCases[axis], handle.position)
        }
        if result.a != drag.model.a || result.b != drag.model.b {
            committing = true
            resized?(result.a, result.b)
        }
        needsDisplay = true
    }
    @discardableResult package func cancelGesture() -> Bool {
        let changed = drag != nil || active != nil
        drag = nil
        active = nil
        activeVectors = [:]
        hovered = nil
        toolTip = nil
        if changed { needsDisplay = true }
        return changed
    }
    package func nudge(direction: SIMD2<Double>?, vertical: Int = 0, step: Int) -> Bool {
        guard drag == nil, let active, let layout, acceptsSelection?(target, layout.a, layout.b) != false else { return false }
        var offset = SIMD3<Int>.zero
        if vertical != 0 {
            guard active.sides.y != 0 else { return true }
            offset.y = vertical * step
        } else if let direction,
            let axis = activeVectors.keys.max(by: {
                abs(simd_dot(simd_normalize(activeVectors[$0]!), direction)) < abs(simd_dot(simd_normalize(activeVectors[$1]!), direction))
            }), let vector = activeVectors[axis]
        {
            offset[axis] = simd_dot(vector, direction) < 0 ? -step : step
        }
        let result = resized(SelectionResize(a: layout.a, b: layout.b, grip: active, height: layout.height), by: offset)
        if layout.structure != nil, (try? BlockSelection(result.a, result.b).validateDocument()) == nil { return true }
        if result.a != layout.a || result.b != layout.b {
            committing = true
            resized?(result.a, result.b)
        }
        return true
    }
    private func ray(at point: CGPoint, camera: CameraSnapshot) -> BlockRay {
        camera.ray(x: Double((point.x - bounds.minX) * 2 / bounds.width - 1), y: Double((point.y - bounds.minY) * 2 / bounds.height - 1))
    }
    private func resized(_ model: SelectionResize, by offset: SIMD3<Int>) -> (a: BlockPosition, b: BlockPosition) {
        let result = model.resized(by: offset)
        guard let structure = layout?.structure, !trimming else { return result }
        let kept = structure.keepingContents(BlockSelection(result.a, result.b))
        return (kept.lower, kept.upper)
    }
    private var trimming: Bool { allowsStructureTrim?() ?? (layout?.trimming == true) }

    package override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let clip = NSBezierPath(rect: bounds)
        for rect in layout?.exclusions ?? [] { clip.appendRect(rect.insetBy(dx: -2, dy: -2)) }
        clip.windingRule = .evenOdd
        clip.addClip()
        let candidate = drag.map { resized($0.model, by: $0.offset) }
        let shown = candidate.map { BlockSelection($0.a, $0.b) }
        if let shown, trimming, let structure = layout?.structure, structure.removesContents(shown) {
            for region in structure.outside(shown) { drawTrimmed(region) }
        }
        if let shown { drawDragOutline(shown) }
        func location(_ grip: SelectionResize.Grip) -> SIMD3<Double>? {
            guard let shown else { return nil }
            let low = shown.lower.vector
            let high = shown.upper.vector + 1
            var value = (low + high) / 2
            for axis in grip.axes { value[axis] = grip.sides[axis] < 0 ? low[axis] : high[axis] }
            return value
        }
        if let handle = handles.first(where: { $0.grip == hovered || $0.grip == active }), let (a, b) = handle.edge {
            var first = a
            var last = b
            if let point = location(handle.grip), let shown, let axis = (0..<3).first(where: { handle.grip.sides[$0] == 0 }) {
                var a = point
                var b = point
                a[axis] = shown.lower.vector[axis]
                b[axis] = shown.upper.vector[axis] + 1
                first = project(a) ?? first
                last = project(b) ?? last
            }
            let path = NSBezierPath()
            path.move(to: first)
            path.line(to: last)
            NSColor.black.withAlphaComponent(0.8).setStroke()
            path.lineWidth = 6
            path.stroke()
            NSColor.white.setStroke()
            path.lineWidth = 3
            path.stroke()
        }
        for handle in handles where handle.grip.axes.count != 2 || handle.grip == hovered || handle.grip == active {
            let selected = handle.grip == active || handle.grip == hovered
            var point = location(handle.grip).flatMap(project) ?? handle.point
            if layout?.structure != nil, let axis = handle.grip.axes.first, let vector = handle.vectors[axis] {
                let original = project(handle.position) ?? handle.point
                let anchor = shown == nil ? original : point
                if let position = location(handle.grip), handle.grip == active {
                    let delta = (position[axis] - handle.position[axis]) * vector
                    point = CGPoint(x: handle.point.x + delta.x, y: handle.point.y + delta.y)
                } else if shown != nil {
                    point.x += handle.point.x - original.x
                    point.y += handle.point.y - original.y
                }
                drawStructureHandle(at: point, anchor: anchor, direction: simd_normalize(vector), selected: selected)
                continue
            }
            let size: CGFloat = selected ? 10 : handle.grip.axes.count == 1 ? 7 : 8
            let rect = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
            NSColor.black.withAlphaComponent(0.85).setStroke()
            let outline = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
            outline.lineWidth = 2
            outline.stroke()
            (selected ? NSColor.systemYellow : NSColor.white).setFill()
            NSBezierPath(rect: rect).fill()
        }
        guard let drag, let selection = shown else { return }
        let d = selection.dimensions
        let suffix =
            layout?.structure == nil
            ? "Selection only" : layout?.structure?.removesContents(selection) == true ? "Trim · Apply to remove red areas" : "Structure"
        let text = "\(d.x) × \(d.y) × \(d.z) · \(suffix)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black,
        ]
        (text as NSString).draw(
            at: CGPoint(x: max(8, min(bounds.width - 270, drag.point.x + 14)), y: max(8, min(bounds.height - 28, drag.point.y + 14))), withAttributes: attrs)
    }

    private func drawDragOutline(_ selection: BlockSelection) {
        let low = selection.lower.vector
        let high = selection.upper.vector + 1
        let path = NSBezierPath()
        for axis in 0..<3 {
            for s in [0, 1] {
                for t in [0, 1] {
                    var a = low
                    var b = low
                    let other = (0..<3).filter { $0 != axis }
                    a[other[0]] = s == 0 ? low[other[0]] : high[other[0]]
                    a[other[1]] = t == 0 ? low[other[1]] : high[other[1]]
                    b = a
                    b[axis] = high[axis]
                    if let a = project(a), let b = project(b) {
                        path.move(to: a)
                        path.line(to: b)
                    }
                }
            }
        }
        NSColor.black.withAlphaComponent(0.75).setStroke()
        path.lineWidth = 4
        path.stroke()
        (layout?.structure == nil ? NSColor.systemYellow : NSColor.systemCyan).setStroke()
        if layout?.structure != nil { path.setLineDash([5, 4], count: 2, phase: 0) }
        path.lineWidth = layout?.structure == nil ? 2 : 1.5
        path.stroke()
    }

    private func drawStructureHandle(at point: CGPoint, anchor: CGPoint, direction: SIMD2<Double>, selected: Bool) {
        let dark = NSColor(calibratedWhite: 0.08, alpha: 0.95)
        let ink = selected ? NSColor.systemCyan : NSColor.white
        let tether = NSBezierPath()
        tether.move(to: anchor)
        tether.line(to: point)
        dark.setStroke()
        tether.lineWidth = 3
        tether.stroke()
        ink.setStroke()
        tether.lineWidth = 1
        tether.stroke()

        let knob = NSBezierPath(ovalIn: CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16))
        dark.setFill()
        knob.fill()
        knob.lineWidth = 1.5
        knob.stroke()

        let across = SIMD2(-direction.y, direction.x)
        let arrows = NSBezierPath()
        func mark(_ along: Double, _ side: Double = 0) -> CGPoint {
            let offset = direction * along + across * side
            return CGPoint(x: point.x + offset.x, y: point.y + offset.y)
        }
        arrows.move(to: mark(-5))
        arrows.line(to: mark(5))
        for side in [-1.0, 1.0] {
            arrows.move(to: mark(2 * side, 2.5))
            arrows.line(to: mark(5 * side))
            arrows.line(to: mark(2 * side, -2.5))
        }
        arrows.lineWidth = 1.25
        arrows.stroke()
    }

    private func drawTrimmed(_ region: BlockSelection) {
        let lo = region.lower.vector
        let hi = region.upper.vector + 1
        let corners = (0..<8).map { i in project(SIMD3(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z)) }
        for face in [[0, 1, 3, 2], [4, 5, 7, 6], [0, 1, 5, 4], [2, 3, 7, 6], [0, 2, 6, 4], [1, 3, 7, 5]] {
            let points = face.compactMap { corners[$0] }
            guard points.count == 4 else { continue }
            let path = NSBezierPath()
            path.move(to: points[0])
            for point in points.dropFirst() { path.line(to: point) }
            path.close()
            NSColor.systemRed.withAlphaComponent(0.07).setFill()
            path.fill()
            NSColor.systemRed.withAlphaComponent(0.65).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}
