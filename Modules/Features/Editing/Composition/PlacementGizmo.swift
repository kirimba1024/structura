import AppKit
import Editing
import Meshing
import Minecraft
import Rendering
import Voxel
import WorldModel
import simd

@MainActor package final class PlacementGizmo: NSView {
    private static let handleHitRadius = GizmoMetrics.hitRadius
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
        package let expansion: CGPoint?
        package init(axis: Int, start: CGPoint, end: CGPoint, expansion: CGPoint? = nil) {
            self.axis = axis
            self.start = start
            self.end = end
            self.expansion = expansion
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
        package let rect: CGRect
        package var pivot: SIMD3<Double>? = nil
        package var point: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    }
    package struct LookDrag {
        package var lastY: CGFloat
        package var pitch: Double
        package var angles: SIMD2<Double>
        package let pitchSign: Double
    }
    package var move: ((BlockAxis, SIMD3<Double>) -> Void)?
    package var expand: ((BlockAxis, Int) -> Void)?
    package var started: (() -> Void)?
    package var finished: (() -> Void)?
    package var cancelled: (() -> Void)?
    package var rotate: ((SIMD2<Double>) -> Void)?
    package var rotateBlocks: ((BlockAxis, Int) -> Void)?
    package var rotateAtPivot: ((BlockAxis, Int, SIMD3<Double>) -> Void)?
    package var mirrorBlocks: ((BlockAxis) -> Void)?
    package private(set) var selectedAxis: BlockAxis?
    package private(set) var selectedPivot: SIMD3<Double>?
    package private(set) var mirrorRect: CGRect?
    package private(set) var hoveredMirror = false
    private var pressedMirror: BlockAxis?
    private var edgePivotPicking = false
    private var pressedEdge: (axis: BlockAxis, pivot: SIMD3<Double>, point: CGPoint)?
    package var acceptsTarget: ((Target?) -> Bool)?
    package private(set) var projection: GizmoProjection?
    package private(set) var handles: [Handle] = []
    package private(set) var hoveredAxis: Int?
    package private(set) var hoveredHandle = false
    package private(set) var hoveredExpansion = false
    package private(set) var ringDrag: RingDrag?
    package private(set) var quarterTurns: [QuarterTurn] = []
    package private(set) var hoveredTurn: QuarterTurn?
    package private(set) var lookHovered = false
    package private(set) var lookDrag: LookDrag?
    package private(set) var translationDelta: Double?
    private var rotation = SIMD2<Double>.zero
    private var snapping = true
    private var pitchRange: ClosedRange<Double> = -90...90
    private var isEntity = false
    private var changed = false
    private var origin: SIMD3<Double>?
    private var dragging: (handle: Handle, origin: SIMD3<Double>, constraint: ConstraintDrag, projection: GizmoProjection, expansion: Bool)?
    package var isExpanding: Bool { dragging?.expansion == true }
    package private(set) var pressedTurn: QuarterTurn?
    private var tracking: NSTrackingArea?
    private var target: Target?
    package private(set) var bodyBox: OutlineBox?
    package private(set) var moveSource: OutlineBox?
    private var movementCenter: SIMD3<Double>? { bodyBox.map { ($0.lower + $0.upper) / 2 } ?? projection?.center }
    private struct LayoutKey: Equatable {
        let position: SIMD3<Double>
        let forward: SIMD3<Float>
        let aspect: Float
        let span: Float?
        let bounds: CGRect
        let selection: BlockSelection?
        let source: BlockSelection?
        let pose: EntityPose?
        let pitch: Bool
        let pitchRange: ClosedRange<Double>
        let discrete: Bool
        let head: EntityHeadPose.Guide?
        let snap: Bool
        let pivot: SIMD3<Double>?
        let box: OutlineBox?
        let axes: Set<BlockAxis>
        let controls: CGRect?
        let canExpand: Bool
        let keepsPlacementOrigin: Bool
    }
    private var layoutKey: LayoutKey?
    private(set) var keepsPlacementOrigin = false
    package var rotationTitleRect: CGRect? { nil }
    package var rotationControlRects: [CGRect] { quarterTurns.map(\.rect) + (mirrorRect.map { [$0] } ?? []) }
    package var interactionControlRects: [CGRect] {
        rotationControlRects
            + handles.map { handle in
                CGRect(
                    x: min(handle.start.x, handle.end.x), y: min(handle.start.y, handle.end.y), width: abs(handle.end.x - handle.start.x),
                    height: abs(handle.end.y - handle.start.y)
                ).insetBy(dx: -12, dy: -12)
            } + handles.compactMap { $0.expansion.map { CGRect(x: $0.x - 12, y: $0.y - 12, width: 24, height: 24) } }
            + (projection?.look.map { [$0.rect] } ?? [])
    }
    package var rotationControlBounds: CGRect? { rotationControlRects.reduce(nil) { $0?.union($1) ?? $1 } }
    package var isDragging: Bool { dragging != nil || ringDrag != nil || lookDrag != nil || pressedTurn != nil || pressedMirror != nil || pressedEdge != nil }
    package override var isOpaque: Bool { false }

    package func update(
        camera: CameraSnapshot, selection: BlockSelection?, sourceSelection: BlockSelection? = nil, pose: EntityPose? = nil, pitch: Bool = true,
        pitchRange: ClosedRange<Double> = -90...90, snap: Bool = true, pivot: SIMD3<Double>? = nil, box: OutlineBox? = nil, target: Target? = nil,
        rotationAxes: Set<BlockAxis> = BlockAxis.all, controlBounds: CGRect? = nil, head: EntityHeadPose.Guide? = nil, discrete: Bool = false,
        canExpand: Bool = false, edgePivotPicking: Bool = false, keepsPlacementOrigin: Bool = false
    ) {
        self.edgePivotPicking = edgePivotPicking
        if self.target != target {
            cancelGesture()
            selectedAxis = nil
            selectedPivot = nil
            self.target = target
            layoutKey = nil
        }
        guard ringDrag == nil, pressedTurn == nil, pressedMirror == nil, pressedEdge == nil, !isExpanding else { return }
        let key = LayoutKey(
            position: camera.position, forward: camera.forward, aspect: camera.aspect, span: camera.orthographicSpan, bounds: bounds,
            selection: selection, source: sourceSelection, pose: pose, pitch: pitch, pitchRange: pitchRange, discrete: discrete, head: head,
            snap: snap, pivot: pivot, box: box, axes: rotationAxes, controls: controlBounds, canExpand: canExpand, keepsPlacementOrigin: keepsPlacementOrigin)
        guard layoutKey != key else { return }
        layoutKey = key
        self.keepsPlacementOrigin = keepsPlacementOrigin
        snapping = snap
        self.pitchRange = pitchRange
        isEntity = pose != nil
        rotation = pose.map { SIMD2($0.yaw, $0.pitch) } ?? .zero
        origin = pose?.position ?? selection?.lower.vector
        bodyBox = box ?? selection.map { OutlineBox($0) }
        moveSource = selection == nil ? nil : sourceSelection.map { OutlineBox($0) }
        guard let origin else {
            if projection != nil || !handles.isEmpty || hoveredAxis != nil {
                projection = nil
                handles = []
                quarterTurns = []
                mirrorRect = nil
                hoveredTurn = nil
                hoveredAxis = nil
                needsDisplay = true
            }
            return
        }
        let center: SIMD3<Double>
        let extent: Double
        if let pose {
            center = box.map { ($0.lower + $0.upper) / 2 } ?? pose.position + SIMD3(0, 0.6, 0)
            extent = box.map { simd_length($0.upper - $0.lower) / 2 } ?? 0.8
        } else if let selection {
            center = pivot ?? selection.lower.vector + GridOrientation.identity.pivot(size: selection.dimensions)
            extent = simd_length(SIMD3<Double>(selection.dimensions)) / 2
        } else {
            center = origin
            extent = 0
        }
        projection = GizmoProjection(
            camera: camera, bounds: bounds, center: center, extent: extent, pose: pose, pitch: pitch, axes: rotationAxes, head: head,
            discrete: discrete, controlBounds: controlBounds)
        guard let projection else {
            handles = []
            quarterTurns = []
            mirrorRect = nil
            hoveredTurn = nil
            needsDisplay = true
            return
        }
        if !projection.rings.contains(where: { $0.axis == hoveredAxis }) { hoveredAxis = nil }
        let area = (controlBounds ?? bounds).insetBy(dx: GizmoMetrics.margin, dy: GizmoMetrics.margin)
        var placed: [Handle] = []
        for axis in 0..<3 {
            var vector = SIMD3<Double>.zero
            vector[axis] = 1
            let anchor = movementCenter ?? center
            let viewing = camera.orthographicSpan == nil ? simd_normalize(anchor - camera.position) : SIMD3<Double>(camera.forward)
            guard ConstraintDrag.visible(axis: axis, facing: viewing, previous: handles.contains { $0.axis == axis }) else { continue }
            guard let a = projection.project(anchor), let b = projection.project(anchor + vector * 0.01) else { continue }
            let dx = b.x - a.x
            let dy = b.y - a.y
            let length = hypot(dx, dy)
            guard length > 0.01 else { continue }
            let expansion =
                canExpand
                ? GizmoMetrics.expansionOffsets.lazy.map { offset in
                    let distance = GizmoMetrics.arrowLength + GizmoMetrics.expansionGap * CGFloat(offset)
                    return CGPoint(x: a.x + dx / length * distance, y: a.y + dy / length * distance)
                }.first { point in
                    area.insetBy(dx: GizmoMetrics.expansionRadius, dy: GizmoMetrics.expansionRadius).contains(point)
                        && !placed.compactMap(\.expansion).contains { hypot($0.x - point.x, $0.y - point.y) < Self.handleHitRadius * 2 + 2 }
                        && projection.look?.rect.insetBy(dx: -Self.handleHitRadius, dy: -Self.handleHitRadius).contains(point) != true
                } : nil
            let end =
                expansion.map { CGPoint(x: $0.x - dx / length * GizmoMetrics.expansionGap, y: $0.y - dy / length * GizmoMetrics.expansionGap) }
                ?? CGPoint(x: a.x + dx / length * GizmoMetrics.arrowLength, y: a.y + dy / length * GizmoMetrics.arrowLength)
            placed.append(Handle(axis: axis, start: a, end: end, expansion: expansion))
        }
        handles = placed
        layoutQuarterTurns()
        if let hoveredTurn, !quarterTurns.contains(hoveredTurn) { self.hoveredTurn = nil }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    package func selectAxis(_ axis: BlockAxis, pivot: SIMD3<Double>? = nil) {
        guard projection?.rings.contains(where: { !$0.continuous && $0.axis == axis.index }) == true else { return }
        selectedAxis = axis
        selectedPivot = pivot
        layoutQuarterTurns()
        layoutKey = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    private func layoutQuarterTurns() {
        quarterTurns = []
        mirrorRect = nil
        guard let projection else { return }
        let available = projection.rings.filter { !$0.continuous }.map { BlockAxis.allCases[$0.axis] }
        let axes = isEntity ? available : available.filter { $0 == selectedAxis }
        let area = (layoutKey?.controls ?? bounds).insetBy(dx: GizmoMetrics.margin, dy: GizmoMetrics.margin)
        let cell = GizmoMetrics.cell
        guard area.width >= cell * 3, area.height >= cell else { return }
        var occupied = (handles.map(\.end) + handles.compactMap(\.expansion)).map { CGRect(x: $0.x - 12, y: $0.y - 12, width: 24, height: 24) }
        if let box = bodyBox {
            for grip in SelectionResize.Grip.all {
                var point = (box.lower + box.upper) / 2
                for axis in grip.axes { point[axis] = grip.sides[axis] < 0 ? box.lower[axis] : box.upper[axis] }
                if let point = projection.project(point) { occupied.append(CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)) }
            }
        }
        for (row, axis) in axes.enumerated() {
            let anchor =
                selectedPivot.flatMap { projection.project($0) }
                ?? handles.first(where: { $0.axis == axis.index }).map(\.end) ?? projection.project(projection.center) ?? .zero
            let width = cell * (isEntity ? 2 : 3)
            let points = [
                CGPoint(x: anchor.x + 16, y: anchor.y + 16 + CGFloat(row) * cell),
                CGPoint(x: anchor.x - width - 16, y: anchor.y + 16 + CGFloat(row) * cell),
                CGPoint(x: anchor.x - width / 2, y: anchor.y - cell - 20 - CGFloat(row) * cell),
            ]
            guard let rect = SceneControlLayout.frame(size: CGSize(width: width, height: cell), preferred: points, in: area, excluding: occupied) else {
                continue
            }
            occupied.append(rect.insetBy(dx: -4, dy: -4))
            for (column, quarters) in [1, -1].enumerated() {
                quarterTurns.append(
                    QuarterTurn(
                        axis: axis, quarters: quarters, rect: CGRect(x: rect.minX + CGFloat(column) * cell, y: rect.minY, width: cell, height: cell),
                        pivot: selectedPivot))
            }
            if !isEntity { mirrorRect = CGRect(x: rect.minX + cell * 2, y: rect.minY, width: cell, height: cell) }
        }
    }

    package override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    package override func mouseMoved(with event: NSEvent) {
        guard !isDragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        if mirrorRect?.contains(point) == true {
            if !hoveredMirror || hoveredTurn != nil || hoveredAxis != nil || lookHovered { needsDisplay = true }
            hoveredMirror = true
            hoveredAxis = nil
            hoveredTurn = nil
            hoveredHandle = false
            hoveredExpansion = false
            lookHovered = false
            let hint = "Mirror " + (selectedAxis?.rawValue ?? "") + "\nReflect the selection. In Preview, choose Apply or Cancel."
            if toolTip != hint { toolTip = hint }
            return
        }
        if hoveredMirror {
            hoveredMirror = false
            needsDisplay = true
        }
        let turn = quarter(at: point)
        let look = lookHit(point)
        let expansion = turn == nil && !look ? expansion(at: point) : nil
        let movement = expansion ?? (turn == nil && !look ? handle(at: point) : nil)
        let edge = movement == nil && turn == nil && !look ? edge(at: point) : nil
        let next = look ? nil : movement?.axis ?? turn?.axis.index ?? ring(at: point)?.ring.axis ?? edge?.axis.index
        let tip = next.map { axis in
            expansion != nil
                ? "Expand along " + ["X", "Y", "Z"][axis]
                    + "\nDrag the circle to repeat the selected pattern in either direction. Esc cancels. Release for one undoable expansion."
                : movement != nil
                    ? "Move along " + ["X", "Y", "Z"][axis]
                        + "\nDrag the arrow along its world axis. Click without dragging for Rotate and Mirror. Release for one undoable move."
                    : "Change facing\nDrag the disc to turn the creature. Shift uses 5° steps."
        }
        let hint =
            turn.map {
                let title = "Rotate " + $0.axis.rawValue.uppercased() + ($0.quarters > 0 ? " +90°" : " −90°")
                let anchor: String
                if $0.pivot == nil, keepsPlacementOrigin {
                    anchor = " · Keep To coordinates"
                } else {
                    let pivot = $0.pivot ?? projection?.center ?? .zero
                    anchor =
                        ($0.pivot == nil ? " around the block-grid pivot" : " around the selected edge")
                        + String(format: " (%.1f, %.1f, %.1f)", pivot.x, pivot.y, pivot.z)
                }
                return title + anchor + "\nIn Preview, choose Apply or Cancel. R / Shift-R turns around Y."
            }
            ?? (look
                ? "Head tilt\nDrag this control up or down to tilt the head. The body keeps its facing; use the disc at the feet to turn it."
                : edge != nil ? "Rotate around this edge\nClick to choose the hinge axis without changing or applying the preview." : tip)
        if toolTip != hint { toolTip = hint }
        let handle = movement != nil
        if next != hoveredAxis || handle != hoveredHandle || (expansion != nil) != hoveredExpansion || turn != hoveredTurn || look != lookHovered {
            hoveredAxis = next
            hoveredHandle = handle
            hoveredExpansion = expansion != nil
            hoveredTurn = turn
            lookHovered = look
            needsDisplay = true
        }
    }
    package override func mouseExited(with event: NSEvent) {
        toolTip = nil
        if hoveredMirror {
            hoveredMirror = false
            needsDisplay = true
        }
        if !isDragging, hoveredAxis != nil || hoveredTurn != nil || lookHovered {
            hoveredAxis = nil
            hoveredHandle = false
            hoveredExpansion = false
            hoveredTurn = nil
            lookHovered = false
            needsDisplay = true
        }
    }
    package override func resetCursorRects() {
        for handle in handles {
            addCursorRect(
                CGRect(
                    x: min(handle.start.x, handle.end.x), y: min(handle.start.y, handle.end.y), width: abs(handle.end.x - handle.start.x),
                    height: abs(handle.end.y - handle.start.y)
                ).insetBy(dx: -Self.handleHitRadius, dy: -Self.handleHitRadius), cursor: .openHand)
        }
        for point in handles.compactMap(\.expansion) {
            addCursorRect(
                CGRect(x: point.x - Self.handleHitRadius, y: point.y - Self.handleHitRadius, width: Self.handleHitRadius * 2, height: Self.handleHitRadius * 2),
                cursor: .openHand)
        }
        for rect in rotationControlRects { addCursorRect(rect, cursor: .pointingHand) }
        for ring in projection?.rings ?? [] where ring.continuous {
            addCursorRect(CGRect(x: ring.grabber.x - 10, y: ring.grabber.y - 10, width: 20, height: 20), cursor: .openHand)
        }
        if let look = projection?.look { addCursorRect(look.rect, cursor: .resizeUpDown) }
    }
    private func quarter(at point: CGPoint) -> QuarterTurn? { quarterTurns.first { $0.rect.contains(point) } }
    private func lookHit(_ point: CGPoint) -> Bool {
        projection?.look?.rect.contains(point) == true
    }

    private func handleTipDistance(_ point: CGPoint) -> CGFloat {
        handles.map { hypot($0.end.x - point.x, $0.end.y - point.y) }.min() ?? .infinity
    }
    private func expansion(at point: CGPoint) -> Handle? {
        handles.filter { $0.expansion.map { hypot($0.x - point.x, $0.y - point.y) <= Self.handleHitRadius } == true }
            .min { hypot($0.expansion!.x - point.x, $0.expansion!.y - point.y) < hypot($1.expansion!.x - point.x, $1.expansion!.y - point.y) }
    }

    private func handle(at point: CGPoint) -> Handle? {
        guard let handle = handles.min(by: { distance(point, $0) < distance(point, $1) }), distance(point, handle) <= Self.handleHitRadius else { return nil }
        let tip = handleTipDistance(point)
        if lookHit(point) { return nil }
        if let ring = grabber(at: point), hypot(ring.grabber.x - point.x, ring.grabber.y - point.y) < tip { return nil }
        return handle
    }
    private func distance(_ p: CGPoint, _ handle: Handle) -> CGFloat {
        let a = handle.start
        let b = handle.end
        let dx = b.x - a.x
        let dy = b.y - a.y
        let t = max(0.2, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy)))
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }
    package override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return mirrorRect?.contains(local) == true || quarter(at: local) != nil || lookHit(local) || expansion(at: local) != nil || handle(at: local) != nil
            || ring(at: local) != nil || edge(at: local) != nil ? self : nil
    }
    private func edge(at point: CGPoint) -> (axis: BlockAxis, pivot: SIMD3<Double>)? {
        guard edgePivotPicking, let projection, let box = bodyBox else { return nil }
        var nearest: (axis: BlockAxis, pivot: SIMD3<Double>, distance: Double, depth: Double)?
        for axis in 0..<3 {
            for s in [0, 1] {
                for t in [0, 1] {
                    let other = (0..<3).filter { $0 != axis }
                    var a = box.lower
                    a[other[0]] = s == 0 ? box.lower[other[0]] : box.upper[other[0]]
                    a[other[1]] = t == 0 ? box.lower[other[1]] : box.upper[other[1]]
                    var b = a
                    b[axis] = box.upper[axis]
                    guard let start = projection.project(a), let end = projection.project(b),
                        let hit = Self.ringPosition(point, points: [start, end]), hit.distance <= 5
                    else { continue }
                    let pivot = (a + b) / 2
                    let depth = simd_length_squared(pivot - projection.camera.position)
                    if nearest == nil || hit.distance < nearest!.distance - 0.1 || abs(hit.distance - nearest!.distance) <= 0.1 && depth < nearest!.depth {
                        nearest = (BlockAxis.allCases[axis], pivot, hit.distance, depth)
                    }
                }
            }
        }
        return nearest.map { ($0.axis, $0.pivot) }
    }

    private func grabber(at point: CGPoint) -> GizmoProjection.Ring? {
        let nearest = projection?.rings.filter(\.continuous).min {
            hypot($0.grabber.x - point.x, $0.grabber.y - point.y) < hypot($1.grabber.x - point.x, $1.grabber.y - point.y)
        }
        return nearest.flatMap { hypot($0.grabber.x - point.x, $0.grabber.y - point.y) <= 12 ? $0 : nil }
    }
    private func ring(at point: CGPoint) -> (ring: GizmoProjection.Ring, angle: Double)? {
        if let ring = grabber(at: point) { return (ring, ring.grabberAngle) }
        var nearest: (ring: GizmoProjection.Ring, angle: Double, distance: Double)?
        for ring in projection?.rings ?? [] where ring.continuous {
            guard let hit = Self.ringPosition(point, points: ring.points), hit.distance <= 12 else { continue }
            let distance = hit.distance - (ring.axis == hoveredAxis ? 2 : 0)
            if nearest == nil || distance < nearest!.distance { nearest = (ring, hit.angle, distance) }
        }
        return nearest.map { ($0.ring, $0.angle) }
    }

    package static func ringPosition(_ point: CGPoint, points: [CGPoint]) -> (angle: Double, distance: Double)? {
        guard points.count > 1 else { return nil }
        var nearest: (angle: Double, distance: Double)?
        for i in 0..<points.count - 1 {
            let a = points[i]
            let b = points[i + 1]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let length = dx * dx + dy * dy
            guard length > 0.000001 else { continue }
            let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length))
            let distance = hypot(point.x - a.x - t * dx, point.y - a.y - t * dy)
            if nearest == nil || distance < nearest!.distance {
                nearest = ((Double(i) + t) * 2 * .pi / Double(points.count - 1), distance)
            }
        }
        return nearest
    }

    package override func draw(_ dirtyRect: NSRect) { drawGizmo() }

    package override func accessibilityChildren() -> [Any]? {
        let expected = target
        func action(_ label: String, _ rect: CGRect, _ press: @escaping @MainActor () -> Bool) -> NSAccessibilityElement {
            let element = GizmoAccessibilityAction(press: { [weak self] in
                guard let self, self.acceptsTarget?(expected) ?? true else { return false }
                return press()
            })
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(label)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(rect)
            return element
        }
        var result: [NSAccessibilityElement] = handles.filter { handle in projection?.rings.contains { !$0.continuous && $0.axis == handle.axis } == true }.map
        { handle in
            action("\(BlockAxis.allCases[handle.axis].rawValue) axis actions", CGRect(x: handle.end.x - 14, y: handle.end.y - 14, width: 28, height: 28)) {
                [weak self] in
                self?.selectAxis(BlockAxis.allCases[handle.axis])
                return self != nil
            }
        }
        result += quarterTurns.map { turn in
            action("Rotate \(turn.axis.rawValue) \(turn.quarters*90) degrees", turn.rect) { [weak self] in
                guard let self, self.quarterTurns.contains(turn) else { return false }
                self.started?()
                if let pivot = turn.pivot, let rotate = self.rotateAtPivot {
                    rotate(turn.axis, turn.quarters, pivot)
                } else {
                    self.rotateBlocks?(turn.axis, turn.quarters)
                }
                self.finished?()
                return true
            }
        }
        if let rect = mirrorRect, let axis = selectedAxis {
            result.append(
                action("Mirror \(axis.rawValue)", rect) { [weak self] in
                    guard let self, self.selectedAxis == axis, self.mirrorRect != nil else { return false }
                    self.started?()
                    self.mirrorBlocks?(axis)
                    self.finished?()
                    return true
                })
        }
        return result
    }

    package override func mouseDown(with event: NSEvent) {
        guard acceptsTarget?(target) ?? true else {
            cancelGesture()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        changed = false
        if mirrorRect?.contains(point) == true, let selectedAxis {
            pressedMirror = selectedAxis
            started?()
            needsDisplay = true
            return
        }
        if let turn = quarter(at: point) {
            pressedTurn = turn
            started?()
            needsDisplay = true
            return
        }
        if let look = projection?.look, lookHit(point) {
            let pitch = rotation.y.isFinite ? rotation.y : 0
            lookDrag = LookDrag(
                lastY: point.y, pitch: max(pitchRange.lowerBound, min(pitchRange.upperBound, pitch)), angles: rotation, pitchSign: look.pitchSign)
            started?()
            needsDisplay = true
            NSCursor.resizeUpDown.set()
            return
        }
        let expansion = expansion(at: point)
        if expansion == nil, handle(at: point) == nil, let hit = ring(at: point), let projection {
            let gesture = RotationGesture(
                plane: hit.ring.plane, ray: projection.ray(at: point), point: SIMD2(Double(point.x), Double(point.y)),
                tangent: projection.tangent(of: hit.ring, at: hit.angle), fallbackScale: 80)
            ringDrag = RingDrag(ring: hit.ring, rotation: rotation, startAngle: hit.angle, gesture: gesture)
            hoveredAxis = hit.ring.axis
            started?()
            needsDisplay = true
            NSCursor.closedHand.set()
            return
        }
        if expansion == nil, handle(at: point) == nil, let edge = edge(at: point) {
            pressedEdge = (edge.axis, edge.pivot, point)
            return
        }
        guard let handle = expansion ?? handle(at: point), let origin, let projection else { return }
        let ray = projection.ray(at: point)
        let anchor = movementCenter ?? projection.center
        let facing = projection.camera.orthographicSpan == nil ? projection.camera.position - anchor : -SIMD3<Double>(projection.camera.forward)
        guard let constraint = ConstraintDrag(anchor: anchor, axes: [handle.axis], facing: facing, rayOrigin: ray.origin, rayDirection: ray.direction) else {
            return
        }
        dragging = (handle, origin, constraint, projection, expansion != nil)
        hoveredAxis = handle.axis
        hoveredExpansion = expansion != nil
        hoveredHandle = true
        started?()
        needsDisplay = true
    }
    package override func mouseDragged(with event: NSEvent) {
        guard acceptsTarget?(target) ?? true else {
            cancelGesture()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if var drag = lookDrag {
            let delta = Double(point.y - drag.lastY) * drag.pitchSign * GizmoMetrics.headDegreesPerPoint
            guard delta.isFinite, delta != 0 else { return }
            drag.lastY = point.y
            drag.pitch = max(pitchRange.lowerBound, min(pitchRange.upperBound, drag.pitch + delta))
            var pitch = drag.pitch
            let step: Double? = event.modifierFlags.contains(.shift) ? 5 : snapping ? 15 : nil
            if let step, pitch > pitchRange.lowerBound, pitch < pitchRange.upperBound {
                pitch = max(pitchRange.lowerBound, min(pitchRange.upperBound, (pitch / step).rounded() * step))
            }
            let moved = pitch != drag.angles.y
            drag.angles.y = pitch
            lookDrag = drag
            if moved {
                changed = true
                rotate?(drag.angles)
                needsDisplay = true
            }
            return
        }
        if var drag = ringDrag, let projection {
            _ = drag.gesture.update(ray: projection.ray(at: point), point: SIMD2(Double(point.x), Double(point.y)))
            if isEntity, drag.ring.axis == 0 { drag.gesture.limit(to: (-90 - drag.rotation.y)...(90 - drag.rotation.y)) }
            let step: Double? = !isEntity ? 90 : event.modifierFlags.contains(.shift) ? 5 : snapping ? 15 : nil
            let amount = drag.gesture.degrees(step: step)
            guard amount.isFinite, abs(amount) < 1_000_000 else { return }
            if isEntity {
                var result = drag.rotation
                let index = drag.ring.axis == 1 ? 0 : 1
                result[index] += amount
                result.y = max(-90, min(90, result.y))
                drag.amount = result[index] - drag.rotation[index]
                if result != drag.rotation || changed {
                    changed = true
                    rotate?(result)
                }
            } else {
                drag.amount = amount
                if amount != 0 || changed {
                    changed = true
                    rotateBlocks?(BlockAxis.allCases[drag.ring.axis], Int((amount / 90).rounded()))
                }
            }
            ringDrag = drag
            needsDisplay = true
            return
        }
        guard let drag = dragging else { return }
        let ray = drag.projection.ray(at: point)
        guard let displacement = drag.constraint.offset(origin: ray.origin, direction: ray.direction) else { return }
        let limit = drag.expansion ? Double(WorldLimits.horizontal.upperBound) : 512
        let offset = max(-limit, min(limit, displacement[drag.handle.axis]))
        guard changed || abs(offset) > 1e-9 else { return }
        if drag.expansion {
            changed = true
            translationDelta = offset.rounded()
            expand?(BlockAxis.allCases[drag.handle.axis], Int(offset.rounded()))
            needsDisplay = true
            return
        }
        var position = drag.origin
        position[drag.handle.axis] += snapping && !isEntity ? offset.rounded() : offset
        if position != drag.origin || changed {
            if !changed {
                selectedAxis = nil
                selectedPivot = nil
                layoutQuarterTurns()
            }
            changed = true
            translationDelta = position[drag.handle.axis] - drag.origin[drag.handle.axis]
            move?(BlockAxis.allCases[drag.handle.axis], position)
            needsDisplay = true
        }
    }
    package override func mouseUp(with event: NSEvent) {
        guard acceptsTarget?(target) ?? true else {
            cancelGesture()
            return
        }
        if let edge = pressedEdge {
            pressedEdge = nil
            let point = convert(event.locationInWindow, from: nil)
            if hypot(point.x - edge.point.x, point.y - edge.point.y) < 3 { selectAxis(edge.axis, pivot: edge.pivot) }
            needsDisplay = true
            return
        }
        if let axis = pressedMirror {
            pressedMirror = nil
            if mirrorRect?.contains(convert(event.locationInWindow, from: nil)) == true {
                mirrorBlocks?(axis)
                finished?()
            }
            needsDisplay = true
            return
        }
        if let pressedTurn {
            self.pressedTurn = nil
            let point = convert(event.locationInWindow, from: nil)
            if pressedTurn.rect.contains(point) {
                if let pivot = pressedTurn.pivot, let rotateAtPivot {
                    rotateAtPivot(pressedTurn.axis, pressedTurn.quarters, pivot)
                } else {
                    rotateBlocks?(pressedTurn.axis, pressedTurn.quarters)
                }
                finished?()
            }
            needsDisplay = true
            return
        }
        guard isDragging else { return }
        mouseDragged(with: event)
        let clickedAxis = !changed && dragging?.expansion == false ? dragging?.handle.axis : nil
        dragging = nil
        ringDrag = nil
        lookDrag = nil
        translationDelta = nil
        if let clickedAxis, !isEntity { selectAxis(BlockAxis.allCases[clickedAxis]) }
        if changed { finished?() }
        changed = false
        needsDisplay = true
        NSCursor.arrow.set()
    }

    @discardableResult package func cancelGesture() -> Bool {
        let gesture = isDragging
        let active = gesture || hoveredAxis != nil || hoveredTurn != nil || lookHovered
        dragging = nil
        ringDrag = nil
        pressedTurn = nil
        pressedMirror = nil
        pressedEdge = nil
        hoveredMirror = false
        lookDrag = nil
        translationDelta = nil
        changed = false
        hoveredAxis = nil
        hoveredHandle = false
        hoveredExpansion = false
        hoveredTurn = nil
        lookHovered = false
        toolTip = nil
        if gesture, acceptsTarget?(target) ?? true { cancelled?() }
        if active { needsDisplay = true }
        return gesture
    }
}

@MainActor private final class GizmoAccessibilityAction: NSAccessibilityElement {
    private let press: @MainActor () -> Bool
    init(press: @escaping @MainActor () -> Bool) {
        self.press = press
        super.init()
    }
    override func accessibilityPerformPress() -> Bool {
        let press = press
        return MainActor.assumeIsolated { press() }
    }
}
