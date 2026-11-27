import Analysis
import AppKit
import MapsCore
import Meshing
import Metal
import PixelUI
import QuartzCore
import Rendering
import SwiftUI
import Voxel
import WorldModel

@MainActor final class SelectionModelCanvas: NSView {
    private struct AnimationFrame: Equatable {
        let textures: Int
        let entities: Int
        let playback: Int
    }

    private let session: DocumentSession
    private let presentation: ModelPresentation
    private let surface = MetalSurface()
    private var metalLayer: CAMetalLayer { surface.layer }
    private var orbit: ModelOrbit {
        get { presentation.orbit }
        set { presentation.orbit = newValue }
    }
    private var dragging = false {
        didSet {
            guard dragging != oldValue else { return }
            if dragging { NSCursor.closedHand.push() } else { NSCursor.pop() }
        }
    }
    private var acceptsInput: Bool { !session.isFlying }
    private var gestureMonitor: Any?
    private var lastFrame = 0.0
    private var presentationID: UUID?
    private var failedRevision: Int?
    private var installed = -1
    private var prepared: RenderModel?
    private weak var installedRenderer: MetalRenderer?
    private var generation: UInt64 = 0
    private var drawn: (revision: Int, orbit: ModelOrbit, size: CGSize, animation: AnimationFrame, mode: SelectionViewMode)?
    var playback: ModelPlayback?
    private(set) var rendering: (revision: Int, renderer: MetalRenderer, task: Task<Void, Never>)?
    var transparentBackground = false {
        didSet {
            if transparentBackground != oldValue {
                metalLayer.isOpaque = !transparentBackground
                drawn = nil
            }
        }
    }
    var allowsRotation = true {
        didSet { updateToolTip() }
    }
    var reduceMotion = false {
        didSet {
            if reduceMotion != oldValue {
                drawn = nil
                lastFrame = 0
            }
            updateToolTip()
        }
    }

    init(session: DocumentSession, presentation: ModelPresentation) {
        self.session = session
        self.presentation = presentation
        super.init(frame: .zero)
        surface.install(in: self, device: session.device, frameSlots: RenderingResources.frameSlots)
        updateToolTip()
    }
    required init?(coder: NSCoder) { fatalError("Use init(session:presentation:)") }

    private func updateToolTip() {
        toolTip =
            !allowsRotation
            ? "Pinch or scroll to zoom · Reset view restores the camera"
            : reduceMotion
                ? "Pinch or scroll to zoom · drag to turn · automatic motion is off with Reduce Motion"
                : "Pinch or scroll to zoom · drag to turn · Play resumes rotation"
    }

    func advanceMotion(at time: Double) -> Bool {
        if !acceptsInput { dragging = false }
        let delta = lastFrame == 0 ? 0 : time - lastFrame
        lastFrame = time
        let rotating = !reduceMotion && allowsRotation && !dragging && !presentation.rotationPaused && presentation.mode == .model
        if rotating { orbit.advance(delta) }
        return rotating
    }

    func motion(at time: Double) -> (time: Double, entityTime: Double, textures: Bool, entities: Bool, hurt: Float?) {
        let enabled = !reduceMotion
        let matches =
            playback.map { value in
                guard value.target != nil else { return value.clip == .idle || value.clip == .still }
                guard let editing = session.editing, !presentation.running, value.entityKey(in: editing) != nil else { return false }
                return value.target?.modelRevision == nil || value.target?.modelRevision == presentation.modelRevision
            } ?? true
        return (
            enabled ? time : 0,
            enabled ? playback?.time(at: time) ?? time : 0,
            enabled && session.viewOptions.animatedTextures,
            enabled && matches && (playback.map { $0.clip != .still && $0.clip != .hurt } ?? (presentation.model?.hasIdleAnimation == true))
                && presentation.model?.motions.isEmpty == false,
            enabled && !presentation.running
                ? session.editing.flatMap { playback?.modelHurtProgress(in: $0, revision: presentation.modelRevision, at: time) } : nil
        )
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        presentationID = nil
        lastFrame = 0
        surface.disconnect()
        detachInput()
        guard window != nil else { return }
        gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
            guard let self else { return event }
            return filterGesture(event)
        }
        surface.connect(activity: { [weak self] in self?.frameActivity ?? .paused }, draw: { [weak self] in self?.displayFrame($0) })
        resize()
    }

    func filterGesture(_ event: NSEvent) -> NSEvent? {
        guard acceptsInput, let window, event.window === window, window.isKeyWindow, window.attachedSheet == nil,
            !isHiddenOrHasHiddenAncestor, bounds.contains(convert(event.locationInWindow, from: nil))
        else { return event }
        if event.type == .magnify { magnify(with: event) } else { scrollWheel(with: event) }
        return nil
    }

    override func layout() {
        super.layout()
        resize()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resize()
    }

    private func resize() {
        if surface.resize() { drawn = nil }
    }

    override func viewDidHide() {
        super.viewDidHide()
        surface.invalidate()
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        surface.invalidate()
    }

    var frameActivity: MetalFrameActivity {
        _ = session.renderer
        _ = presentation.modelRevision
        guard let model = presentation.model, presentation.mode == .model, presentation.failure == nil else { return .paused }
        if dragging { return .interactive }
        let rotating = allowsRotation && !presentation.rotationPaused
        let animated =
            model.hasAnimatedTextures && session.viewOptions.animatedTextures
            || (playback.map { $0.isPlaying(at: CACurrentMediaTime()) } ?? model.hasIdleAnimation)
        if !reduceMotion && (rotating || animated) { return .animation }
        _ = presentation.orbit
        return .onDemand
    }

    private func displayFrame(_ update: CAMetalDisplayLink.Update) {
        render(texture: update.drawable.texture, drawable: update.drawable, at: CACurrentMediaTime())
    }

    func invalidateSurface() { surface.invalidate() }

    private var frameKey: ModelFrameKey? {
        session.renderer.map { ModelFrameKey(renderer: $0, content: .selection(presentation.modelRevision), generation: generation) }
    }

    private func accepts(_ key: ModelFrameKey) -> Bool { !Task.isCancelled && frameKey == key }

    func cancelObsoleteFrame() {
        guard let rendering else { return }
        if isHiddenOrHasHiddenAncestor || presentation.model == nil || rendering.revision != presentation.modelRevision
            || rendering.renderer !== session.renderer
        {
            rendering.task.cancel()
        }
    }

    func render(texture: any MTLTexture, drawable: (any CAMetalDrawable)? = nil, at time: Double) {
        cancelObsoleteFrame()
        guard !isHiddenOrHasHiddenAncestor, let renderer = session.renderer, rendering == nil else { return }
        let rotating = advanceMotion(at: time)
        let revision = presentation.modelRevision
        let install = revision != installed || installedRenderer !== renderer || prepared == nil
        guard revision != failedRevision else {
            presentationID = nil
            return
        }
        guard let model = presentation.model else {
            presentationID = nil
            if install {
                installed = revision
                drawn = nil
                prepared = nil
                installedRenderer = renderer
            }
            return
        }
        let size = bounds.size
        let motion = motion(at: time)
        let animation = AnimationFrame(
            textures: model.hasAnimatedTextures && motion.textures ? Int(motion.time * 20) : 0,
            entities: motion.entities || motion.hurt != nil ? Int(motion.entityTime * 60) : 0,
            playback: reduceMotion ? 0 : playback?.revision ?? 0)
        if !install, let drawn, drawn.orbit == orbit, drawn.size == size, drawn.animation == animation, drawn.mode == presentation.mode {
            let animating =
                !reduceMotion
                && (model.hasAnimatedTextures && motion.textures || motion.entities && playback?.paused != true
                    || playback.map { $0.clip == .hurt && !$0.paused } == true)
            if !rotating && !animating { presentationID = nil }
            return
        }
        let aspect = Float(max(1, size.width) / max(1, size.height))
        var frame = ModelFrame(
            texture: texture, drawable: drawable,
            eye: orbit.eye(center: model.center, halfExtent: model.halfExtent, aspect: aspect, projectionTangent: CameraSnapshot.tangent), center: model.center,
            aspect: aspect, animatedTextures: motion.textures, animatedEntities: motion.entities, time: motion.time, entityTime: motion.entityTime,
            hurtProgress: motion.hurt,
            transparentBackground: transparentBackground, entityClip: playback?.clip ?? .idle, entityClipTime: playback?.position(at: time))
        if presentationID == nil { presentationID = UUID() }
        frame.presentationID = presentationID
        frame.presentationIsPrimary = !session.showsScene
        frame.presentationState = surface.presentationState
        frame.presentationActivity = surface.currentActivity.rawValue
        frame.targetFPS = surface.targetFPS > 0 ? surface.targetFPS : nil
        frame.requestedAt = time
        let nextDrawn = (revision, orbit, size, animation, presentation.mode)
        let key = ModelFrameKey(renderer: renderer, content: .selection(revision), generation: generation)
        rendering = (
            revision, renderer,
            Task { [self] in
                defer {
                    rendering = nil
                    surface.invalidate()
                }
                do {
                    let ready = try await preparedModel(model, revision: revision, renderer: renderer, install: install, key: key)
                    guard accepts(key) else { return }
                    let accepted = await renderer.drawModel(
                        frame, model: ready,
                        onFailure: { [weak self] message in
                            Task { @MainActor [weak self] in
                                guard let self, self.accepts(key) else { return }
                                self.failedRevision = revision
                                self.drawn = nil
                                if self.presentation.modelFailed(WorldError.invalid(message), revision: revision) { self.session.issues.report(message) }
                            }
                        })
                    if accepted, accepts(key) { drawn = nextDrawn }
                } catch {
                    guard !(error is CancellationError), accepts(key) else { return }
                    failedRevision = revision
                    drawn = nil
                    if presentation.modelFailed(error, revision: revision) {
                        session.issues.report("Unable to display the model: " + error.localizedDescription)
                    }
                    prepared = nil
                }
            }
        )
    }

    private func preparedModel(_ model: SelectionModel, revision: Int, renderer: MetalRenderer, install: Bool, key: ModelFrameKey) async throws -> RenderModel {
        if !install, let prepared { return prepared }
        let ready = try await renderer.prepareModel(model)
        guard accepts(key) else { throw CancellationError() }
        prepared = ready
        installed = revision
        installedRenderer = renderer
        drawn = nil
        return ready
    }

    override func mouseDown(with event: NSEvent) {
        guard acceptsInput else { return }
        if event.clickCount == 2 {
            orbit = ModelOrbit()
            return
        }
        if allowsRotation {
            dragging = true
            surface.interact()
        }
    }
    override func mouseDragged(with event: NSEvent) {
        if acceptsInput, allowsRotation, presentation.mode == .model {
            surface.interact()
            orbit.drag(dx: event.deltaX, dy: event.deltaY)
        }
    }
    override func mouseUp(with event: NSEvent) {
        dragging = false
        surface.invalidate()
    }
    override func magnify(with event: NSEvent) {
        if acceptsInput {
            surface.interact()
            orbit.magnify(event.magnification)
        }
    }
    override func scrollWheel(with event: NSEvent) {
        guard acceptsInput else { return }
        surface.interact()
        orbit.zoom(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8))
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            generation &+= 1
            rendering?.task.cancel()
            detachInput()
            surface.disconnect()
            prepared = nil
            installedRenderer = nil
            installed = -1
            dragging = false
        }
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
    @Bindable var presentation: ModelPresentation
    var playback: ModelPlayback? = nil
    var allowsRotation = true
    var transparentBackground = false
    func makeNSView(context: Context) -> SelectionModelCanvas {
        let view = SelectionModelCanvas(session: session, presentation: presentation)
        configure(view)
        return view
    }
    func updateNSView(_ nsView: SelectionModelCanvas, context: Context) { configure(nsView) }
    private func configure(_ view: SelectionModelCanvas) {
        view.isHidden = presentation.model == nil
        view.cancelObsoleteFrame()
        view.transparentBackground = transparentBackground
        view.reduceMotion = reduceMotion
        view.allowsRotation = allowsRotation
        view.playback = playback
        view.invalidateSurface()
    }
}
