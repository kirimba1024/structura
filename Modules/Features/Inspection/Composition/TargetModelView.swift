import Analysis
import AppKit
import Inspection
import Meshing
import Metal
import PixelUI
import QuartzCore
import Rendering
import SwiftUI

struct TargetModelView: NSViewRepresentable {
    let session: DocumentSession
    @Bindable var preview: CursorPreview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> TargetModelCanvas { TargetModelCanvas() }
    func updateNSView(_ view: TargetModelCanvas, context: Context) {
        view.update(session: session, preview: preview, reduceMotion: reduceMotion)
    }
}

@MainActor final class TargetModelCanvas: NSView {
    private let surface = MetalSurface()
    private var metalLayer: CAMetalLayer { surface.layer }
    private weak var session: DocumentSession?
    private weak var preview: CursorPreview?
    private var renderer: MetalRenderer?
    private var model: SelectionModel?
    private(set) var ready: RenderModel?
    private var token: UUID?
    private(set) var preparation: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var submitted = false
    private var drawnSize: CGSize?
    private var started = 0.0
    private var reduceMotion = false
    override var isOpaque: Bool { false }

    init() {
        super.init(frame: .zero)
        surface.install(in: self, device: nil, frameSlots: RenderingResources.frameSlots, opaque: false)
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    func update(session: DocumentSession, preview: CursorPreview, reduceMotion: Bool) {
        let motionChanged = self.reduceMotion != reduceMotion
        if motionChanged { drawnSize = nil }
        self.reduceMotion = reduceMotion
        self.session = session
        self.preview = preview
        if preview.running || preview.model == nil {
            guard token != nil else { return }
            generation &+= 1
            preparation?.cancel()
            preparation = nil
            ready = nil
            model = nil
            token = nil
            drawnSize = nil
            surface.invalidate()
            return
        }
        guard token != preview.modelID || renderer !== session.renderer else {
            prepare()
            if motionChanged { surface.invalidate() }
            return
        }
        generation &+= 1
        preparation?.cancel()
        preparation = nil
        ready = nil
        drawnSize = nil
        token = preview.modelID
        model = preview.model
        renderer = session.renderer
        if metalLayer.device !== session.device { metalLayer.device = session.device }
        started = CACurrentMediaTime()
        prepare()
        surface.invalidate()
    }

    private var frameKey: ModelFrameKey? {
        guard let renderer, renderer === session?.renderer, let token, preview?.modelID == token, preview?.running == false else { return nil }
        return ModelFrameKey(renderer: renderer, content: .target(token), generation: generation)
    }

    private func accepts(_ key: ModelFrameKey) -> Bool { !Task.isCancelled && frameKey == key }

    private func prepare() {
        guard window != nil, preparation == nil, ready == nil, let renderer, let model, let token else { return }
        let generation = generation
        let key = ModelFrameKey(renderer: renderer, content: .target(token), generation: generation)
        preparation = Task { [weak self] in
            defer { if self?.generation == generation { self?.preparation = nil } }
            do {
                let ready = try await renderer.prepareModel(model)
                guard let self, self.accepts(key) else { return }
                self.ready = ready
                self.surface.invalidate()
            } catch {
                guard !(error is CancellationError), let self, self.accepts(key) else { return }
                self.preview?.modelFailed(error.localizedDescription, id: token)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        surface.disconnect()
        guard window != nil else {
            generation &+= 1
            preparation?.cancel()
            preparation = nil
            ready = nil
            model = nil
            token = nil
            renderer = nil
            return
        }
        if let session, let preview { update(session: session, preview: preview, reduceMotion: reduceMotion) }
        prepare()
        surface.connect(activity: { [weak self] in self?.frameActivity ?? .paused }, draw: { [weak self] in self?.displayFrame($0) })
        resize()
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
        if surface.resize() { drawnSize = nil }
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
        guard frameKey != nil, ready != nil, preview?.message.isEmpty == true else { return .paused }
        return reduceMotion ? .onDemand : .animation
    }

    private func displayFrame(_ update: CAMetalDisplayLink.Update) {
        guard let window, window.occlusionState.contains(.visible), !isHiddenOrHasHiddenAncestor, !submitted, let renderer, let model, let ready, let token,
            let key = frameKey, preview?.message.isEmpty == true, !(reduceMotion && drawnSize == bounds.size)
        else { return }
        let size = bounds.size
        let pixels = metalLayer.drawableSize
        let still = reduceMotion
        let aspect = Float(max(1, size.width) / max(1, size.height))
        let now = CACurrentMediaTime()
        let orbit = ModelOrbit(azimuth: 35 + (still ? 0 : (now - started) * 96))
        var frame = ModelFrame(
            texture: update.drawable.texture, drawable: update.drawable,
            eye: orbit.eye(center: model.center, halfExtent: model.halfExtent, aspect: aspect, projectionTangent: CameraSnapshot.tangent),
            center: model.center, aspect: aspect, animatedTextures: !still && session?.viewOptions.animatedTextures == true,
            time: still ? 0 : now, transparentBackground: true)
        frame.presentationIsPrimary = false
        frame.presentationState = surface.presentationState
        frame.presentationActivity = surface.currentActivity.rawValue
        frame.targetFPS = surface.targetFPS > 0 ? surface.targetFPS : nil
        submitted = true
        Task { [weak self] in
            guard self?.accepts(key) == true, self?.reduceMotion == still, self?.bounds.size == size, self?.metalLayer.drawableSize == pixels else {
                self?.submitted = false
                self?.surface.requestFrame()
                return
            }
            let accepted = await renderer.drawModel(
                frame, model: ready,
                onFailure: { [weak self] message in
                    Task { @MainActor [weak self] in
                        guard let self, self.accepts(key) else { return }
                        self.preview?.modelFailed(message, id: token)
                    }
                })
            guard let self else { return }
            self.submitted = false
            guard accepted, self.accepts(key), self.bounds.size == size, self.metalLayer.drawableSize == pixels, self.reduceMotion == still else {
                self.surface.requestFrame()
                return
            }
            if still { self.drawnSize = size }
        }
    }
}
