import AppKit
import Metal
import QuartzCore
import SwiftUI

struct ModelOrbit: Equatable, Sendable {
    var azimuth = 35.0
    var elevation = 29.0

    mutating func advance(_ seconds: Double) { azimuth = (azimuth+30*min(0.05,max(0,seconds))).truncatingRemainder(dividingBy: 360) }

    mutating func drag(dx: Double,dy: Double) {
        azimuth = (azimuth-dx*0.5).truncatingRemainder(dividingBy: 360)
        elevation = min(80,max(-80,elevation+dy*0.5))
    }

    func eye(center: SIMD3<Float>,radius: Float,aspect: Float) -> SIMD3<Float> {
        let a = azimuth * .pi/180,e = elevation * .pi/180
        let distance = max(2,radius/CameraSnapshot.tangent/min(1,max(0.1,aspect))*1.15)
        return center+SIMD3(Float(sin(a)*cos(e)),Float(sin(e)),Float(cos(a)*cos(e)))*distance
    }
}

@MainActor final class SelectionModelCanvas: NSView, @preconcurrency CAMetalDisplayLinkDelegate {
    private let session: EditorSession
    private let projections: ProjectionSession
    private let metalLayer = CAMetalLayer()
    private var link: CAMetalDisplayLink?
    private var tracking: NSTrackingArea?
    private var orbit = ModelOrbit()
    private var hovering = false
    private var dragging = false
    private var lastFrame = 0.0
    private var installed = -1
    private var drawn: (revision: Int,orbit: ModelOrbit,size: CGSize)?
    private var submitting = false

    init(session: EditorSession,projections: ProjectionSession) {
        self.session = session; self.projections = projections
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(metalLayer)
        metalLayer.device = session.device; metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = true; metalLayer.maximumDrawableCount = 3; metalLayer.isOpaque = true
        toolTip = "Drag to turn · hover pauses"
    }
    required init?(coder: NSCoder) { fatalError("Use init(session:projections:)") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { return }
        let link = CAMetalDisplayLink(metalLayer: metalLayer)
        link.delegate = self; link.preferredFrameLatency = 2
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30,maximum: 60,preferred: 60)
        link.add(to: .main,forMode: .common); self.link = link
        resize()
    }

    override func layout() { super.layout(); resize() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resize() }

    private func resize() {
        let scale = window?.backingScaleFactor ?? 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        metalLayer.frame = bounds; metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1,bounds.width*scale),height: max(1,bounds.height*scale))
        CATransaction.commit()
        drawn = nil
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink,needsUpdate update: CAMetalDisplayLink.Update) {
        let time = CACurrentMediaTime(),delta = lastFrame == 0 ? 0 : time-lastFrame
        lastFrame = time
        if !hovering && !dragging { orbit.advance(delta) }
        guard let renderer = session.renderer,!submitting else { return }
        let revision = projections.modelRevision,install = revision != installed
        guard let model = projections.model else {
            if install { installed = revision; drawn = nil; Task { await renderer.setModel(nil,revision: UInt64(revision)) } }
            return
        }
        let size = bounds.size
        if !install,let drawn,drawn.orbit == orbit,drawn.size == size { return }
        installed = revision; drawn = (revision,orbit,size); submitting = true
        let aspect = Float(max(1,size.width)/max(1,size.height))
        let frame = ModelFrame(texture: update.drawable.texture,drawable: update.drawable,eye: orbit.eye(center: model.center,radius: model.radius,aspect: aspect),center: model.center,aspect: aspect)
        Task {
            if install { await renderer.setModel(model,revision: UInt64(revision)) }
            await renderer.drawModel(frame); submitting = false
        }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: .zero,options: [.activeInKeyWindow,.mouseEnteredAndExited,.inVisibleRect],owner: self)
        addTrackingArea(tracking); self.tracking = tracking; super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { dragging = true; NSCursor.closedHand.push() }
    override func mouseDragged(with event: NSEvent) { orbit.drag(dx: event.deltaX,dy: event.deltaY) }
    override func mouseUp(with event: NSEvent) { dragging = false; NSCursor.pop() }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { link?.invalidate(); link = nil; if dragging { dragging = false; NSCursor.pop() } }
        super.viewWillMove(toWindow: newWindow)
    }
}

struct SelectionModelView: NSViewRepresentable {
    let session: EditorSession
    let projections: ProjectionSession
    func makeNSView(context: Context) -> SelectionModelCanvas { SelectionModelCanvas(session: session,projections: projections) }
    func updateNSView(_ nsView: SelectionModelCanvas,context: Context) {}
}
