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
    private var prepared: RenderModel?
    private weak var installedRenderer: MetalRenderer?
    private var generation: UInt64 = 0
    private var drawn: (revision: Int,orbit: ModelOrbit,size: CGSize,animation: Int,mode: SelectionViewMode)?
    var playback: ModelPlayback?
    private var submitting = false
    var transparentBackground = false {
        didSet {
            if transparentBackground != oldValue { metalLayer.isOpaque = !transparentBackground; drawn = nil }
        }
    }
    var allowsRotation = true {
        didSet { updateToolTip() }
    }
    var reduceMotion = false {
        didSet {
            if reduceMotion != oldValue { drawn = nil; lastFrame = 0 }
            updateToolTip()
        }
    }

    init(session: DocumentSession,projections: ProjectionSession) {
        self.session = session; self.projections = projections
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(metalLayer)
        metalLayer.device = session.device; metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = true; metalLayer.maximumDrawableCount = RenderingResources.frameSlots; metalLayer.isOpaque = true
        updateToolTip()
    }
    required init?(coder: NSCoder) { fatalError("Use init(session:projections:)") }

    private func updateToolTip() {
        toolTip = !allowsRotation ? "Pinch or scroll to zoom · Reset view restores the camera" : reduceMotion
            ? "Pinch or scroll to zoom · drag to turn · automatic motion is off with Reduce Motion"
            : "Pinch or scroll to zoom · drag to turn · Play resumes rotation"
    }

    func advanceMotion(at time: Double) -> Bool {
        let delta = lastFrame == 0 ? 0 : time-lastFrame
        lastFrame = time
        let rotating = !reduceMotion && allowsRotation && !dragging && !projections.rotationPaused && projections.mode == .model
        if rotating { orbit.advance(delta) }
        return rotating
    }

    func motion(at time: Double) -> (time: Double,textures: Bool,entities: Bool,hurt: Float?) {
        let enabled = !reduceMotion
        return (enabled ? playback?.time(at: time) ?? time : 0,
                enabled && session.viewOptions.animatedTextures,
                enabled && (playback.map { $0.clip == .idle } ?? (!projections.rotationPaused && session.viewOptions.animatedTextures)) && projections.model?.motions.isEmpty == false,
                enabled && !projections.running ? session.editing.flatMap { playback?.modelHurtProgress(in: $0,revision: projections.modelRevision,at: time) } : nil)
    }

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
        guard !isHiddenOrHasHiddenAncestor,let renderer = session.renderer,!submitting else { return }
        let time = CACurrentMediaTime(),rotating = advanceMotion(at: time)
        let revision = projections.modelRevision,install = revision != installed || installedRenderer !== renderer || prepared == nil
        guard revision != failedRevision else { presentationID = nil; return }
        guard let model = projections.model else {
            presentationID = nil
            if install { installed = revision; drawn = nil; prepared = nil; installedRenderer = renderer }
            return
        }
        let size = bounds.size
        let motion = motion(at: time)
        let animation = reduceMotion ? 0 : playback.map { ($0.revision & 1023)*1_000_000+Int(motion.time*60) % 1_000_000 } ?? ((model.hasAnimatedTextures && motion.textures || motion.entities) ? Int(time*20) : 0)
        if !install,let drawn,drawn.orbit == orbit,drawn.size == size,drawn.animation == animation,drawn.mode == projections.mode {
            let animating = !reduceMotion && (model.hasAnimatedTextures && motion.textures || motion.entities && playback?.paused != true
                || playback.map { $0.clip == .hurt && !$0.paused } == true)
            if !rotating && !animating { presentationID = nil }
            return
        }
        submitting = true
        let aspect = Float(max(1,size.width)/max(1,size.height))
        var frame = ModelFrame(texture: update.drawable.texture,drawable: update.drawable,eye: orbit.eye(center: model.center,halfExtent: model.halfExtent,aspect: aspect,projectionTangent: CameraSnapshot.tangent),center: model.center,aspect: aspect,animatedTextures: motion.textures,animatedEntities: motion.entities,time: motion.time,hurtProgress: motion.hurt,transparentBackground: transparentBackground)
        if presentationID == nil { presentationID = UUID() }
        frame.presentationID = presentationID
        frame.presentationIsPrimary = !session.showsScene
        frame.presentationState = window?.occlusionState.contains(.visible) != true ? "Occluded" : NSApp.isActive ? "Foreground" : "Background"
        frame.requestedAt = time
        let nextDrawn = (revision,orbit,size,animation,projections.mode)
        let ticket = generation
        Task { [self] in
            defer { submitting = false }
            do {
                let ready = try await preparedModel(model,revision: revision,renderer: renderer,install: install,generation: ticket)
                guard generation == ticket,session.renderer === renderer,projections.modelRevision == revision else { return }
                let accepted = await renderer.drawModel(frame,model: ready,onFailure: { [weak self] message in
                    Task { @MainActor [weak self] in
                        guard let self,self.generation == ticket,self.session.renderer === renderer,self.projections.modelRevision == revision else { return }
                        self.failedRevision = revision; self.drawn = nil
                        self.projections.modelFailed(WorldError.invalid(message),revision: revision)
                        self.session.issues.report(message)
                    }
                })
                if accepted,generation == ticket,session.renderer === renderer,projections.modelRevision == revision { drawn = nextDrawn }
            } catch {
                guard !(error is CancellationError),generation == ticket,session.renderer === renderer,projections.modelRevision == revision else { return }
                failedRevision = revision; drawn = nil
                projections.modelFailed(error,revision: revision)
                session.issues.report("Unable to display the selection model: "+error.localizedDescription)
                prepared = nil
            }
        }
    }

    private func preparedModel(_ model: SelectionModel,revision: Int,renderer: MetalRenderer,install: Bool,generation: UInt64) async throws -> RenderModel {
        if !install,let prepared { return prepared }
        let ready = try await renderer.prepareModel(model)
        guard self.generation == generation,session.renderer === renderer,projections.modelRevision == revision else { throw CancellationError() }
        prepared = ready; installed = revision; installedRenderer = renderer; drawn = nil
        return ready
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { orbit = ModelOrbit(); return }
        if allowsRotation { dragging = true; NSCursor.closedHand.push() }
    }
    override func mouseDragged(with event: NSEvent) { if allowsRotation,projections.mode == .model { orbit.drag(dx: event.deltaX,dy: event.deltaY) } }
    override func mouseUp(with event: NSEvent) { if dragging { dragging = false; NSCursor.pop() } }
    override func magnify(with event: NSEvent) { orbit.magnify(event.magnification) }
    override func scrollWheel(with event: NSEvent) {
        orbit.zoom(event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 1 : 8))
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { generation &+= 1; detachInput(); link?.invalidate(); link = nil; prepared = nil; installedRenderer = nil; installed = -1; if dragging { dragging = false; NSCursor.pop() } }
        super.viewWillMove(toWindow: newWindow)
    }
    private func detachInput() {
        if let gestureMonitor { NSEvent.removeMonitor(gestureMonitor) }
        gestureMonitor = nil
    }
}

struct SelectionModelView: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: DocumentSession
    let projections: ProjectionSession
    var playback: ModelPlayback? = nil
    var allowsRotation = true
    var transparentBackground = false
    func makeNSView(context: Context) -> SelectionModelCanvas {
        let view = SelectionModelCanvas(session: session,projections: projections)
        configure(view)
        return view
    }
    func updateNSView(_ nsView: SelectionModelCanvas,context: Context) { configure(nsView) }
    private func configure(_ view: SelectionModelCanvas) {
        view.isHidden = projections.model == nil
        view.transparentBackground = transparentBackground
        view.reduceMotion = reduceMotion; view.allowsRotation = allowsRotation; view.playback = playback
    }
}
