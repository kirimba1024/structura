import Analysis
import AppKit
import Meshing
import PixelUI
import SwiftUI
import WorldModel

struct IsolateProjectionImage: NSViewRepresentable {
    let image: CGImage
    let projection: ProjectionView
    let groundY: Int?
    @Binding var viewport: ProjectionViewport

    func makeNSView(context: Context) -> IsolateProjectionCanvas { IsolateProjectionCanvas(frame: .zero) }

    func updateNSView(_ view: IsolateProjectionCanvas, context: Context) {
        view.image = image
        view.projection = projection
        view.groundY = groundY
        view.viewport = viewport
        view.changed = { viewport = $0 }
        view.setAccessibilityLabel(projection.geometry.projection.title + " projection of the whole Isolate")
        view.setAccessibilityValue("Zoom \(Int((viewport.zoom * 100).rounded())) percent")
        view.needsDisplay = true
    }
}

@MainActor final class IsolateProjectionCanvas: NSView {
    var image: CGImage?
    var projection: ProjectionView?
    var groundY: Int?
    var viewport = ProjectionViewport()
    var changed: (ProjectionViewport) -> Void = { _ in }
    private let pointerLifetime = PointerGestureLifetime()
    private var previousPoint: CGPoint?
    private var pressedPoint: CGPoint?
    private var dragged = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        toolTip = "Drag or two-finger scroll to pan · Wheel or pinch to zoom · 0 to fit"
        setAccessibilityHelp(toolTip)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        pointerLifetime.move(to: newWindow) { [weak self] in self?.cancelPointerGesture() }
        super.viewWillMove(toWindow: newWindow)
    }
    override func viewDidHide() {
        super.viewDidHide()
        cancelPointerGesture()
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        cancelPointerGesture()
        return true
    }

    private var imageSize: SIMD2<Int> { projection.map { viewport.frameSize(for: $0) } ?? SIMD2(image?.width ?? 0, image?.height ?? 0) }
    private var viewportSize: SIMD2<Double> { SIMD2(Double(bounds.width), Double(bounds.height)) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(Appearance.input).setFill()
        bounds.fill()
        guard let image else { return }
        let geometry = projection.map { viewport.imageRect(for: $0, in: viewportSize) } ?? viewport.imageRect(image: imageSize, in: viewportSize)
        let rect = CGRect(x: geometry.origin.x, y: geometry.origin.y, width: geometry.size.x, height: geometry.size.y)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width), height: CGFloat(image.height)))
            .draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if let groundY, let projection, projection.geometry.projection.verticalAxis == 1 {
            let row = projection.geometry.coordinate(.init(x: projection.geometry.bounds.lower.x, y: groundY, z: projection.geometry.bounds.lower.z)).y
            if (0..<projection.geometry.height).contains(row) {
                let y = rect.minY + (Double(row) + 0.5) / Double(projection.geometry.height) * rect.height
                let line = NSBezierPath()
                line.move(to: CGPoint(x: rect.minX, y: y))
                line.line(to: CGPoint(x: rect.maxX, y: y))
                line.lineWidth = 1
                NSColor(Color.orange).setStroke()
                line.stroke()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        previousPoint = point
        pressedPoint = point
        dragged = event.clickCount > 1
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let pressedPoint else { return }
        guard dragged || hypot(point.x - pressedPoint.x, point.y - pressedPoint.y) >= 4 else { return }
        dragged = true
        if let previousPoint, previousPoint != point {
            viewport.pan(by: SIMD2(Double(point.x - previousPoint.x), Double(point.y - previousPoint.y)), image: imageSize, in: viewportSize)
            publish()
        }
        previousPoint = point
    }

    override func mouseUp(with event: NSEvent) {
        if dragged { mouseDragged(with: event) }
        cancelPointerGesture()
    }

    private func cancelPointerGesture() {
        previousPoint = nil
        pressedPoint = nil
        dragged = false
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.option) {
            viewport.pan(by: SIMD2(-Double(event.scrollingDeltaX), -Double(event.scrollingDeltaY)), image: imageSize, in: viewportSize)
        } else {
            zoom(pow(1.12, Double(event.scrollingDeltaY)), at: convert(event.locationInWindow, from: nil))
            return
        }
        publish()
    }

    override func magnify(with event: NSEvent) {
        zoom(max(0.01, 1 + Double(event.magnification)), at: convert(event.locationInWindow, from: nil))
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "0":
            viewport.fit(projection)
            publish()
        case "+", "=": zoom(2)
        case "-": zoom(0.5)
        default: super.keyDown(with: event)
        }
    }

    private func zoom(_ factor: Double, at point: CGPoint? = nil) {
        viewport.magnify(by: factor, image: imageSize, in: viewportSize, at: point.map { SIMD2(Double($0.x), Double($0.y)) })
        publish()
    }

    private func publish() {
        needsDisplay = true
        changed(viewport)
    }
}
