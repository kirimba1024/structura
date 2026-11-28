import AppKit
import Editing
import Meshing
import PixelUI
import Rendering
import SwiftUI
import Voxel
import WorldModel

@MainActor package final class SelectionCornerLabels: NSView {
    private struct Corner {
        let second: Bool
        let point: BlockPosition
        let marker: CGRect
        let edges: [(CGPoint, CGPoint)]
        let host: NSHostingView<SelectionCornerReadout>?
    }
    package var blocked: ((CGPoint) -> Bool)?
    private var corners: [Corner] = []
    private var activations = [0, 0]
    private weak var editing: EditingSession?
    private var releaseInput: (() -> Void)?
    private struct LayoutKey: Equatable {
        let position: SIMD3<Double>
        let forward: SIMD3<Float>
        let aspect: Float
        let span: Float?
        let bounds: CGRect
        let area: CGRect
        let exclusions: [CGRect]
        let points: [BlockPosition]
        let document: ObjectIdentifier
        let selection: UInt64
        let preview: UInt64
        let busy: Bool
    }
    private var layoutKey: LayoutKey?
    package override var isOpaque: Bool { false }
    package var controlRects: [CGRect] { corners.compactMap { $0.host?.frame } }
    package static let readoutFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    fileprivate static let letterWidth: CGFloat = 18
    fileprivate static let fieldSpacing: CGFloat = 4
    fileprivate static let barWidth: CGFloat = 2
    fileprivate static let barGap: CGFloat = 3
    fileprivate static func ink(second: Bool) -> Color { Appearance.sceneAxes[second ? 2 : 0] }
    package static func fieldWidth(_ value: Int) -> CGFloat {
        barWidth + barGap + ceil((String(value) as NSString).size(withAttributes: [.font: readoutFont]).width)
    }
    package static func readoutWidth(_ point: BlockPosition) -> CGFloat {
        letterWidth + BlockAxis.allCases.reduce(CGFloat.zero) { $0 + fieldSpacing + fieldWidth(point[$1]) }
    }

    package func update(
        camera: CameraSnapshot, editing: EditingSession?, enabled: Bool, controlBounds: CGRect, excluding: [CGRect], releaseInput: @escaping () -> Void
    ) {
        self.editing = editing
        self.releaseInput = releaseInput
        guard enabled, let editing, let a = editing.cornerA, editing.selectedEntity == nil else {
            layoutKey = nil
            if !corners.isEmpty {
                for corner in corners { corner.host?.removeFromSuperview() }
                corners = []
                needsDisplay = true
            }
            return
        }
        let placed = editing.presentedPreview?.proposal.placement
        let points: [BlockPosition]
        if let placed {
            points = placed.selection.volume == 1 ? [placed.selection.lower] : [placed.selection.lower, placed.selection.upper]
        } else {
            points = editing.cornerB.map { $0 != a ? [a, $0] : [a] } ?? [a]
        }
        let key = LayoutKey(
            position: camera.position, forward: camera.forward, aspect: camera.aspect, span: camera.orthographicSpan,
            bounds: bounds, area: controlBounds, exclusions: excluding, points: points, document: ObjectIdentifier(editing),
            selection: editing.selectionModel.targetVersion, preview: editing.previewTicket, busy: editing.busy)
        guard key != layoutKey else { return }
        layoutKey = key
        var occupied = excluding
        var next: [Corner] = []
        for (index, point) in points.enumerated() {
            let low = point.vector
            let high = low + 1
            func project(_ p: SIMD3<Double>) -> CGPoint? {
                guard let v = camera.project(p), v.x.isFinite, v.y.isFinite else { return nil }
                return CGPoint(x: (Double(v.x) + 1) * bounds.width / 2, y: (Double(v.y) + 1) * bounds.height / 2)
            }
            var marker = CGRect.null
            var edges: [(CGPoint, CGPoint)] = []
            for axis in 0..<3 {
                for s in [0, 1] {
                    for t in [0, 1] {
                        let other = (0..<3).filter { $0 != axis }
                        var a = low
                        a[other[0]] = s == 0 ? low[other[0]] : high[other[0]]
                        a[other[1]] = t == 0 ? low[other[1]] : high[other[1]]
                        var b = a
                        b[axis] = high[axis]
                        if let a = project(a), let b = project(b) {
                            edges.append((a, b))
                            marker = marker.union(CGRect(origin: a, size: .zero)).union(CGRect(origin: b, size: .zero))
                        }
                    }
                }
            }
            guard !marker.isNull, marker.intersects(bounds) else { continue }
            let second = index == 1
            let host: NSHostingView<SelectionCornerReadout>?
            if let rect = Self.labelRect(marker: marker, width: Self.readoutWidth(point), in: controlBounds, excluding: occupied) {
                let root = SelectionCornerReadout(editing: editing, point: point, second: second, activation: activations[index], releaseInput: releaseInput)
                let label: NSHostingView<SelectionCornerReadout>
                if let previous = corners.first(where: { $0.second == second }), let existing = previous.host {
                    label = existing
                    if previous.point != point || label.rootView.editing !== editing || label.rootView.activation != activations[index]
                        || label.rootView.editable != (editing.preview == nil && !editing.busy)
                    {
                        label.rootView = root
                    }
                } else {
                    label = NSHostingView(rootView: root)
                    addSubview(label)
                }
                label.frame = rect
                occupied.append(rect.insetBy(dx: -4, dy: -4))
                host = label
            } else {
                host = nil
            }
            next.append(Corner(second: second, point: point, marker: marker, edges: points.count == 2 ? edges : [], host: host))
        }
        for previous in corners {
            if let host = previous.host, !next.contains(where: { $0.host === host }) { host.removeFromSuperview() }
        }
        corners = next
        needsDisplay = true
    }

    package static func labelRect(marker: CGRect, width: CGFloat, in area: CGRect, excluding: [CGRect]) -> CGRect? {
        let area = area.insetBy(dx: 8, dy: 8)
        let height: CGFloat = 28
        guard area.width >= width, area.height >= height else { return nil }
        let candidates = [
            CGPoint(x: marker.midX - width / 2, y: marker.maxY + 12),
            CGPoint(x: marker.maxX + 12, y: marker.midY - height / 2),
            CGPoint(x: marker.minX - width - 12, y: marker.midY - height / 2),
            CGPoint(x: marker.midX - width / 2, y: marker.minY - height - 12),
        ]
        let size = CGSize(width: width, height: height)
        return SceneControlLayout.frame(size: size, preferred: candidates, in: area, excluding: excluding + [marker.insetBy(dx: -4, dy: -4)])
            ?? SceneControlLayout.frame(size: size, preferred: candidates, in: area, excluding: excluding)
    }

    package override func hitTest(_ point: NSPoint) -> NSView? {
        let point = convert(point, from: superview)
        if corners.contains(where: { $0.host?.frame.contains(point) == true }) { return super.hitTest(convert(point, to: superview)) }
        guard editing?.preview == nil, editing?.busy == false, blocked?(point) != true else { return nil }
        return corners.contains(where: { $0.host != nil && $0.marker.contains(point) }) ? self : nil
    }

    package override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let corner = corners.first(where: { $0.host != nil && $0.marker.contains(point) }), let host = corner.host, let editing else { return }
        let slot = corner.second ? 1 : 0
        releaseInput?()
        activations[slot] += 1
        host.rootView = SelectionCornerReadout(
            editing: editing, point: corner.point, second: corner.second, activation: activations[slot], releaseInput: releaseInput ?? {})
    }

    package override func draw(_ dirtyRect: NSRect) {
        for corner in corners where !corner.edges.isEmpty {
            if let rect = corner.host?.frame, !corner.marker.insetBy(dx: -16, dy: -16).intersects(rect) {
                let leader = NSBezierPath()
                let marker = corner.marker
                let start = CGPoint(x: max(marker.minX, min(marker.maxX, rect.midX)), y: max(marker.minY, min(marker.maxY, rect.midY)))
                leader.move(to: start)
                leader.line(to: CGPoint(x: max(rect.minX, min(rect.maxX, start.x)), y: max(rect.minY, min(rect.maxY, start.y))))
                stroke(leader, color: .white.withAlphaComponent(0.6), width: 1)
            }
            let path = NSBezierPath()
            for (a, b) in corner.edges {
                path.move(to: a)
                path.line(to: b)
            }
            stroke(path, color: NSColor(Self.ink(second: corner.second)), width: 1.75)
        }
    }

    private func stroke(_ path: NSBezierPath, color: NSColor, width: CGFloat) {
        NSColor.black.withAlphaComponent(0.7).setStroke()
        path.lineWidth = width + 1.5
        path.stroke()
        color.setStroke()
        path.lineWidth = width
        path.stroke()
    }
}

private struct SelectionCornerReadout: View {
    private struct InputIdentity: Equatable {
        let document: ObjectIdentifier
        let selection: UInt64
    }
    @Bindable var editing: EditingSession
    let point: BlockPosition
    let second: Bool
    let activation: Int
    let releaseInput: () -> Void
    @State private var active: BlockAxis?
    @State private var text = ""
    @State private var invalid = false
    @State private var inputIdentity: InputIdentity?
    @FocusState private var focused: BlockAxis?
    var editable: Bool { editing.preview == nil && !editing.busy }
    private var identity: InputIdentity { InputIdentity(document: ObjectIdentifier(editing), selection: editing.selectionModel.targetVersion) }
    var body: some View {
        HStack(spacing: SelectionCornerLabels.fieldSpacing) {
            Button(second ? "B" : "A") { begin(.x) }.buttonStyle(.plain).fontWeight(.semibold)
                .foregroundStyle(SelectionCornerLabels.ink(second: second))
                .frame(width: SelectionCornerLabels.letterWidth, height: 28).contentShape(Rectangle())
                .hoverHint("Selection corner \(second ? "B" : "A")\nEdit whole-block coordinates here. White handles resize the boundary.")
            ForEach(BlockAxis.allCases, id: \.self) { axis in
                HStack(spacing: SelectionCornerLabels.barGap) {
                    Rectangle().fill(invalid && active == axis ? Color.red : Appearance.axes[axis.index])
                        .frame(width: SelectionCornerLabels.barWidth, height: 12)
                    if active == axis {
                        TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing).focused($focused, equals: axis)
                            .onSubmit { commit(axis) }.onExitCommand {
                                active = nil
                                focused = nil
                                invalid = false
                            }
                            .accessibilityLabel("Corner \(second ? "B" : "A") \(axis.rawValue)")
                    } else {
                        Text(String(point[axis])).contentShape(Rectangle()).onTapGesture { begin(axis) }
                            .accessibilityLabel("Corner \(second ? "B" : "A") \(axis.rawValue), \(point[axis])")
                            .accessibilityAction { begin(axis) }
                    }
                }.frame(width: SelectionCornerLabels.fieldWidth(point[axis]), height: 28)
                    .contentShape(Rectangle()).onTapGesture { if active != axis { begin(axis) } }
                    .hoverHint(
                        "\(axis.rawValue) · \(point[axis])\nRange: \(coordinateRange(axis).lowerBound)…\(coordinateRange(axis).upperBound) blocks. Return accepts; Esc cancels. The contents stay in place."
                    )
            }
        }.font(Font(SelectionCornerLabels.readoutFont)).modifier(SceneReadoutAppearance())
            .disabled(!editable)
            .onChange(of: activation) { _, _ in begin(.x) }
            .onChange(of: editing.selectionModel.targetVersion) { _, _ in
                active = nil
                focused = nil
                invalid = false
            }
            .onChange(of: focused) { _, value in
                if value == nil {
                    active = nil
                    invalid = false
                }
            }
    }
    private func begin(_ axis: BlockAxis) {
        guard editable, ((second ? editing.cornerB : editing.cornerA) ?? editing.cornerA) == point else { return }
        releaseInput()
        inputIdentity = identity
        text = String(point[axis])
        active = axis
        invalid = false
        focused = axis
    }
    private func commit(_ axis: BlockAxis) {
        guard editable, inputIdentity == identity else {
            active = nil
            focused = nil
            invalid = false
            return
        }
        let range = coordinateRange(axis)
        guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-")), range.contains(value) else {
            invalid = true
            return
        }
        editing.setCornerCoordinate(value, second: second, axis: axis)
        active = nil
        focused = nil
        invalid = false
    }

    private func coordinateRange(_ axis: BlockAxis) -> ClosedRange<Int> {
        axis == .y ? editing.height.minimum...(editing.height.maximum - 1) : CoordinateLimits.horizontal
    }
}
