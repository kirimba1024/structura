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
    private struct FrameConfiguration: Equatable {
        let size: CGSize
        let pixels: CGSize
        let animatedTextures: Bool
        let transparentBackground: Bool
    }

    private let session: DocumentSession
    private let presentation: ModelPresentation
    private let surface = MetalSurface()
    private let pointerLifetime = PointerGestureLifetime()
    private var metalLayer: CAMetalLayer { surface.layer }
    private var orbit: ModelOrbit {
        get { presentation.orbit }
        set { presentation.orbit = newValue }
    }
    private var dragRevision: Int? {
        didSet {
            guard (dragRevision == nil) != (oldValue == nil) else { return }
            if dragRevision == nil { NSCursor.pop() } else { NSCursor.closedHand.push() }
        }
    }
    private var acceptsInput: Bool { !session.isFlying }
    private var canDrag: Bool { acceptsInput && allowsRotation && presentation.mode == .model }
    private var gestureMonitor: Any?
    private var lastFrame = 0.0
    private var presentationID: UUID?
    private var failedRevision: Int?
    private var installed = -1
    private var prepared: RenderModel?
    private weak var installedRenderer: MetalRenderer?
    private var generation: UInt64 = 0
    private var drawn: (orbit: ModelOrbit, configuration: FrameConfiguration, textureTick: Int)?
    private(set) var rendering: (revision: Int, renderer: MetalRenderer, task: Task<Void, Never>)?
    var transparentBackground = false {
        didSet {
            guard transparentBackground != oldValue else { return }
            metalLayer.isOpaque = !transparentBackground
            surface.invalidate()
        }
    }
    var allowsRotation = true {
        didSet {
            guard allowsRotation != oldValue else { return }
            lastFrame = 0
            updateToolTip()
            surface.invalidate()
        }
    }
    var reduceMotion = false {
        didSet {
            guard reduceMotion != oldValue else { return }
            lastFrame = 0
            updateToolTip()
            surface.invalidate()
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
        validatePointerGesture()
        let delta = lastFrame == 0 ? 0 : time - lastFrame
        lastFrame = time
        let rotating = !reduceMotion && allowsRotation && dragRevision == nil && !presentation.rotationPaused && presentation.mode == .model
        if rotating { orbit.advance(delta) }
        return rotating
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
        cancelPointerGesture()
        cancelObsoleteFrame()
        surface.invalidate()
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        surface.invalidate()
    }

    var frameActivity: MetalFrameActivity {
        _ = presentation.modelRevision
        guard session.renderer != nil, let model = presentation.model, presentation.mode == .model, presentation.failure == nil else { return .paused }
        if dragRevision != nil { return .interactive }
        let rotating = allowsRotation && !presentation.rotationPaused
        let animated = model.hasAnimatedTextures && session.viewOptions.animatedTextures
        if !reduceMotion && (rotating || animated) { return .animation }
        _ = presentation.orbit
        return .onDemand
    }

    private func displayFrame(_ update: CAMetalDisplayLink.Update) {
        render(texture: update.drawable.texture, drawable: update.drawable, at: CACurrentMediaTime())
    }

    private var frameConfiguration: FrameConfiguration {
        FrameConfiguration(
            size: bounds.size, pixels: metalLayer.drawableSize, animatedTextures: !reduceMotion && session.viewOptions.animatedTextures,
            transparentBackground: transparentBackground)
    }

    private var frameKey: ModelFrameKey? {
        guard !isHiddenOrHasHiddenAncestor, presentation.mode == .model, let renderer = session.renderer else { return nil }
        return ModelFrameKey(renderer: renderer, content: .selection(presentation.modelRevision), generation: generation)
    }

    private func accepts(_ key: ModelFrameKey) -> Bool { !Task.isCancelled && frameKey == key }

    func cancelObsoleteFrame() {
        guard let rendering else { return }
        if isHiddenOrHasHiddenAncestor || presentation.mode != .model || presentation.model == nil || rendering.revision != presentation.modelRevision
            || rendering.renderer !== session.renderer
        {
            rendering.task.cancel()
        }
    }

    func render(texture: any MTLTexture, drawable: (any CAMetalDrawable)? = nil, at time: Double) {
        cancelObsoleteFrame()
        guard !isHiddenOrHasHiddenAncestor, presentation.mode == .model, let renderer = session.renderer, rendering == nil else { return }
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
        let configuration = frameConfiguration
        let viewOrbit = orbit
        let animating = model.hasAnimatedTextures && configuration.animatedTextures
        let textureTick = animating ? Int(time * 20) : 0
        if !install, let drawn, drawn.orbit == viewOrbit, drawn.configuration == configuration, drawn.textureTick == textureTick {
            if !rotating && !animating { presentationID = nil }
            return
        }
        let aspect = Float(max(1, configuration.size.width) / max(1, configuration.size.height))
        var frame = ModelFrame(
            texture: texture, drawable: drawable,
            eye: viewOrbit.eye(center: model.center, halfExtent: model.halfExtent, aspect: aspect, projectionTangent: CameraSnapshot.tangent),
            center: model.center, aspect: aspect, animatedTextures: configuration.animatedTextures, time: reduceMotion ? 0 : time,
            transparentBackground: configuration.transparentBackground)
        if presentationID == nil { presentationID = UUID() }
        frame.presentationID = presentationID
        frame.presentationIsPrimary = !session.showsScene
        frame.presentationState = surface.presentationState
        frame.presentationActivity = surface.currentActivity.rawValue
        frame.targetFPS = surface.targetFPS > 0 ? surface.targetFPS : nil
        frame.requestedAt = time
        let key = ModelFrameKey(renderer: renderer, content: .selection(revision), generation: generation)
        rendering = (
            revision, renderer,
            Task { [self] in
                var requestNextFrame = true
                defer {
                    rendering = nil
                    if requestNextFrame { surface.requestFrame() }
                }
                do {
                    let ready = try await preparedModel(model, revision: revision, renderer: renderer, install: install, key: key)
                    guard accepts(key), frameConfiguration == configuration else { return }
                    let accepted = await renderer.drawModel(
                        frame, model: ready,
                        onFailure: { [weak self] message in
                            Task { @MainActor [weak self] in
                                guard let self, self.accepts(key), self.frameConfiguration == configuration else { return }
                                self.failedRevision = revision
                                self.drawn = nil
                                if self.presentation.modelFailed(WorldError.invalid(message), revision: revision) { self.session.issues.report(message) }
                            }
                        })
                    if accepted, accepts(key) {
                        drawn = (viewOrbit, configuration, textureTick)
                        requestNextFrame = frameConfiguration != configuration || orbit != viewOrbit
                    }
                } catch {
                    guard !(error is CancellationError), accepts(key) else { return }
                    requestNextFrame = false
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
        cancelPointerGesture()
        guard acceptsInput else { return }
        if event.clickCount == 2 {
            orbit = ModelOrbit()
            return
        }
        if canDrag {
            dragRevision = presentation.modelRevision
            surface.interact()
        }
    }
    override func mouseDragged(with event: NSEvent) {
        validatePointerGesture()
        guard dragRevision != nil else { return }
        surface.interact()
        orbit.drag(dx: event.deltaX, dy: event.deltaY)
    }
    override func mouseUp(with event: NSEvent) { cancelPointerGesture() }
    private func cancelPointerGesture() {
        guard dragRevision != nil else { return }
        dragRevision = nil
        surface.invalidate()
    }
    func validatePointerGesture() {
        if let dragRevision, dragRevision != presentation.modelRevision || !canDrag { cancelPointerGesture() }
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
        pointerLifetime.move(to: newWindow) { [weak self] in self?.cancelPointerGesture() }
        if newWindow !== window {
            generation &+= 1
            rendering?.task.cancel()
        }
        if newWindow == nil {
            detachInput()
            surface.disconnect()
            prepared = nil
            installedRenderer = nil
            installed = -1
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
        view.validatePointerGesture()
    }
}
