import Voxel
import Meshing
import MapsCore
import Rendering
import AppKit
import Metal
import QuartzCore
import SwiftUI

struct ModelOrbit: Equatable, Sendable {
    var azimuth = 35.0
    var elevation = 29.0
    private(set) var scale = 1.0

    mutating func zoom(_ delta: Double) {
        guard delta.isFinite else { return }
        scale = min(16,max(0.25,scale*exp(min(4,max(-4,delta*0.01)))))
    }

    mutating func magnify(_ amount: Double) {
        guard amount.isFinite,amount > -1 else { return }
        scale = min(16,max(0.25,scale*(1+amount)))
    }

    mutating func advance(_ seconds: Double) { azimuth = (azimuth+30*min(0.05,max(0,seconds))).truncatingRemainder(dividingBy: 360) }

    mutating func drag(dx: Double,dy: Double) {
        azimuth = (azimuth-dx*0.5).truncatingRemainder(dividingBy: 360)
        elevation = min(80,max(-80,elevation+dy*0.5))
    }

    func eye(center: SIMD3<Float>,radius: Float,aspect: Float) -> SIMD3<Float> {
        let a = azimuth * .pi/180,e = elevation * .pi/180
        let distance = max(0.25,radius/CameraSnapshot.tangent/min(1,max(0.1,aspect))*1.15)/Float(scale)
        return center+SIMD3(Float(sin(a)*cos(e)),Float(sin(e)),Float(cos(a)*cos(e)))*distance
    }
}

@MainActor final class SelectionModelCanvas: NSView, @preconcurrency CAMetalDisplayLinkDelegate {
    private let session: EditorSession
    private let projections: ProjectionSession
    private let metalLayer = CAMetalLayer()
    private var link: CAMetalDisplayLink?
    private var orbit: ModelOrbit {
        get { projections.orbit }
        set { projections.orbit = newValue }
    }
    private var dragging = false
    private var gestureMonitor: Any?
    private var lastFrame = 0.0
    private var failedRevision: Int?
    private var installed = -1
    private var drawn: (revision: Int,orbit: ModelOrbit,size: CGSize,animation: Int,mode: SelectionViewMode)?
    private var submitting = false
    var allowsRotation = true {
        didSet { toolTip = allowsRotation ? "Pinch or scroll to zoom · drag to turn · release to resume rotation" : "Pinch or scroll to zoom · Reset view restores the camera" }
    }

    init(session: EditorSession,projections: ProjectionSession) {
        self.session = session; self.projections = projections
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(metalLayer)
        metalLayer.device = session.device; metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = true; metalLayer.maximumDrawableCount = 3; metalLayer.isOpaque = true
        toolTip = "Pinch or scroll to zoom · drag to turn · release to resume rotation"
    }
    required init?(coder: NSCoder) { fatalError("Use init(session:projections:)") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        detachInput()
        guard window != nil else { return }
        gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel,.magnify]) { [weak self] event in
            guard let self,let window,event.window === window,window.isKeyWindow,window.attachedSheet == nil,
                  !isHiddenOrHasHiddenAncestor,bounds.contains(convert(event.locationInWindow,from: nil)) else { return event }
            if event.type == .magnify { magnify(with: event) }
            else { scrollWheel(with: event) }
            return nil
        }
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
        if allowsRotation,!dragging,!projections.rotationPaused,projections.mode == .model { orbit.advance(delta) }
        guard let renderer = session.renderer,!submitting else { return }
        let revision = projections.modelRevision,install = revision != installed
        guard revision != failedRevision else { return }
        guard let model = projections.model else {
            if install { installed = revision; drawn = nil; Task { try? await renderer.setModel(nil,revision: UInt64(revision)) } }
            return
        }
        let size = bounds.size
        let animation = model.hasAnimatedTextures && session.viewOptions.animatedTextures ? Int(time*20) : 0
        if !install,let drawn,drawn.orbit == orbit,drawn.size == size,drawn.animation == animation,drawn.mode == projections.mode { return }
        submitting = true
        let aspect = Float(max(1,size.width)/max(1,size.height))
        let frame = ModelFrame(texture: update.drawable.texture,drawable: update.drawable,eye: orbit.eye(center: model.center,radius: model.radius,aspect: aspect),center: model.center,aspect: aspect,animatedTextures: session.viewOptions.animatedTextures,time: time)
        let nextDrawn = (revision,orbit,size,animation,projections.mode)
        Task {
            defer { submitting = false }
            do {
                if install { try await renderer.setModel(model,revision: UInt64(revision)) }
                guard session.renderer === renderer,projections.modelRevision == revision else { return }
                installed = revision; drawn = nextDrawn
                await renderer.drawModel(frame)
            } catch {
                guard session.renderer === renderer,projections.modelRevision == revision else { return }
                failedRevision = revision; drawn = nil
                projections.modelFailed(error,revision: revision)
                session.issues.report("Unable to display the selection model: "+error.localizedDescription)
                try? await renderer.setModel(nil,revision: UInt64(revision))
                await renderer.drawModel(frame)
            }
        }
    }

    override func mouseDown(with event: NSEvent) { if allowsRotation { dragging = true; NSCursor.closedHand.push() } }
    override func mouseDragged(with event: NSEvent) { if allowsRotation,projections.mode == .model { orbit.drag(dx: event.deltaX,dy: event.deltaY) } }
    override func mouseUp(with event: NSEvent) { if dragging { dragging = false; NSCursor.pop() } }
    override func magnify(with event: NSEvent) { orbit.magnify(event.magnification) }
    override func scrollWheel(with event: NSEvent) {
        orbit.zoom(event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 1 : 8))
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { detachInput(); link?.invalidate(); link = nil; if dragging { dragging = false; NSCursor.pop() } }
        super.viewWillMove(toWindow: newWindow)
    }
    private func detachInput() {
        if let gestureMonitor { NSEvent.removeMonitor(gestureMonitor) }
        gestureMonitor = nil
    }
}

struct SelectionModelView: NSViewRepresentable {
    let session: EditorSession
    let projections: ProjectionSession
    var allowsRotation = true
    func makeNSView(context: Context) -> SelectionModelCanvas { SelectionModelCanvas(session: session,projections: projections) }
    func updateNSView(_ nsView: SelectionModelCanvas,context: Context) { nsView.allowsRotation = allowsRotation }
}
