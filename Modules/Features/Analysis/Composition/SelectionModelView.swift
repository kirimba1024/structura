import Analysis
import Voxel
import Meshing
import MapsCore
import Rendering
import WorldModel
import AppKit
import Metal
import QuartzCore
import SwiftUI


@MainActor final class SelectionModelCanvas: NSView, @preconcurrency CAMetalDisplayLinkDelegate {
    private let session: DocumentSession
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
    private var presentationID: UUID?
    private var failedRevision: Int?
    private var installed = -1
    private var drawn: (revision: Int,orbit: ModelOrbit,size: CGSize,animation: Int,mode: SelectionViewMode)?
    var playback: ModelPlayback?
    private var submitting = false
    var allowsRotation = true {
        didSet { toolTip = "Pinch or scroll to zoom · drag to turn · Play resumes rotation" }
    }

    init(session: DocumentSession,projections: ProjectionSession) {
        self.session = session; self.projections = projections
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(metalLayer)
        metalLayer.device = session.device; metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = true; metalLayer.maximumDrawableCount = RenderingResources.frameSlots; metalLayer.isOpaque = true
        toolTip = "Pinch or scroll to zoom · drag to turn · release to resume rotation"
    }
    required init?(coder: NSCoder) { fatalError("Use init(session:projections:)") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        presentationID = nil; lastFrame = 0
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
        let rotating = allowsRotation && !dragging && !projections.rotationPaused && projections.mode == .model
        if rotating { orbit.advance(delta) }
        guard let renderer = session.renderer,!submitting else { return }
        let revision = projections.modelRevision,install = revision != installed
        guard revision != failedRevision else { presentationID = nil; return }
        guard let model = projections.model else {
            presentationID = nil
            if install { installed = revision; drawn = nil; Task { try? await renderer.setModel(nil,revision: UInt64(revision)) } }
            return
        }
        let size = bounds.size
        let motionTime = playback?.time(at: time) ?? time
        let animatesEntity = (playback.map { $0.clip == .idle } ?? (!projections.rotationPaused && session.viewOptions.animatedTextures)) && !model.motions.isEmpty
        let animation = playback.map { ($0.revision & 1023)*1_000_000+Int(motionTime*60) % 1_000_000 } ?? ((model.hasAnimatedTextures && session.viewOptions.animatedTextures || animatesEntity) ? Int(time*20) : 0)
        if !install,let drawn,drawn.orbit == orbit,drawn.size == size,drawn.animation == animation,drawn.mode == projections.mode {
            let animating = model.hasAnimatedTextures && session.viewOptions.animatedTextures || animatesEntity && playback?.paused != true
                || playback.map { $0.clip == .hurt && !$0.paused } == true
            if !rotating && !animating { presentationID = nil }
            return
        }
        submitting = true
        let aspect = Float(max(1,size.width)/max(1,size.height))
        var frame = ModelFrame(texture: update.drawable.texture,drawable: update.drawable,eye: orbit.eye(center: model.center,radius: model.radius,aspect: aspect,projectionTangent: CameraSnapshot.tangent),center: model.center,aspect: aspect,animatedTextures: session.viewOptions.animatedTextures,animatedEntities: animatesEntity,time: motionTime,hurtProgress: playback?.hurtProgress(at: time))
        if presentationID == nil { presentationID = UUID() }
        frame.presentationID = presentationID
        frame.presentationIsPrimary = !session.showsScene
        frame.presentationState = window?.occlusionState.contains(.visible) != true ? "Occluded" : NSApp.isActive ? "Foreground" : "Background"
        frame.requestedAt = time
        let nextDrawn = (revision,orbit,size,animation,projections.mode)
        Task {
            defer { submitting = false }
            do {
                if install { try await renderer.setModel(model,revision: UInt64(revision)) }
                guard session.renderer === renderer,projections.modelRevision == revision else { return }
                installed = revision; drawn = nextDrawn
                await renderer.drawModel(frame,onFailure: { [weak self] message in
                    Task { @MainActor [weak self] in
                        guard let self,self.session.renderer === renderer,self.projections.modelRevision == revision else { return }
                        self.failedRevision = revision; self.drawn = nil
                        self.projections.modelFailed(WorldError.invalid(message),revision: revision)
                        self.session.issues.report(message)
                    }
                })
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

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { orbit = ModelOrbit(); projections.rotationPaused = true; return }
        if allowsRotation { projections.rotationPaused = true; dragging = true; NSCursor.closedHand.push() }
    }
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
    let session: DocumentSession
    let projections: ProjectionSession
    var playback: ModelPlayback? = nil
    var allowsRotation = true
    func makeNSView(context: Context) -> SelectionModelCanvas { SelectionModelCanvas(session: session,projections: projections) }
    func updateNSView(_ nsView: SelectionModelCanvas,context: Context) { nsView.allowsRotation = allowsRotation; nsView.playback = playback }
}
