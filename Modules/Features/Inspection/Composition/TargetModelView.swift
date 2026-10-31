import Analysis
import AppKit
import Inspection
import Meshing
import Metal
import QuartzCore
import Rendering
import SwiftUI

struct TargetModelView: NSViewRepresentable {
    let session: DocumentSession
    @ObservedObject var preview: CursorPreview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> TargetModelCanvas { TargetModelCanvas() }
    func updateNSView(_ view: TargetModelCanvas,context: Context) {
        view.update(session: session,preview: preview,reduceMotion: reduceMotion)
    }
}

@MainActor final class TargetModelCanvas: NSView,@preconcurrency CAMetalDisplayLinkDelegate {
    private let metalLayer = CAMetalLayer()
    private var link: CAMetalDisplayLink?
    private weak var session: DocumentSession?
    private weak var preview: CursorPreview?
    private var renderer: MetalRenderer?
    private var model: SelectionModel?
    private(set) var ready: RenderModel?
    private var token: UUID?
    private var preparation: Task<Void,Never>?
    private var submitted = false
    private var drawnSize: CGSize?
    private var started = 0.0
    private var reduceMotion = false
    override var isOpaque: Bool { false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(metalLayer)
        metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = true
        metalLayer.maximumDrawableCount = RenderingResources.frameSlots
        metalLayer.isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    func update(session: DocumentSession,preview: CursorPreview,reduceMotion: Bool) {
        if self.reduceMotion != reduceMotion { drawnSize = nil }
        self.reduceMotion = reduceMotion
        self.session = session; self.preview = preview
        if preview.running || preview.model == nil {
            preparation?.cancel(); preparation = nil; ready = nil; model = nil; token = nil
            drawnSize = nil
            return
        }
        guard token != preview.modelID || renderer !== session.renderer else { return }
        preparation?.cancel(); preparation = nil; ready = nil; drawnSize = nil
        token = preview.modelID; model = preview.model; renderer = session.renderer
        metalLayer.device = session.device
        started = CACurrentMediaTime()
        prepare()
    }

    private func prepare() {
        guard window != nil,preparation == nil,ready == nil,let renderer,let model,let token else { return }
        preparation = Task { [weak self] in
            defer { if self?.token == token { self?.preparation = nil } }
            do {
                let ready = try await renderer.prepareModel(model)
                guard !Task.isCancelled,let self,self.renderer === renderer,self.token == token else { return }
                self.ready = ready
            } catch {
                guard !Task.isCancelled,let self,self.token == token else { return }
                self.preview?.modelFailed(error.localizedDescription,id: token)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { preparation?.cancel(); preparation = nil; ready = nil; model = nil; token = nil; renderer = nil; return }
        if let session,let preview { update(session: session,preview: preview,reduceMotion: reduceMotion) }
        prepare()
        let link = CAMetalDisplayLink(metalLayer: metalLayer)
        link.delegate = self
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 20,maximum: 30,preferred: 30)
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
        drawnSize = nil
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink,needsUpdate update: CAMetalDisplayLink.Update) {
        guard let window,window.occlusionState.contains(.visible),!isHiddenOrHasHiddenAncestor,!submitted,let renderer,let model,let ready,let token,
              preview?.modelID == token,preview?.running == false,!(reduceMotion && drawnSize == bounds.size) else { return }
        let size = bounds.size,aspect = Float(max(1,size.width)/max(1,size.height)),now = CACurrentMediaTime()
        let orbit = ModelOrbit(azimuth: 35+(reduceMotion ? 0 : (now-started)*24))
        let frame = ModelFrame(texture: update.drawable.texture,drawable: update.drawable,
            eye: orbit.eye(center: model.center,halfExtent: model.halfExtent,aspect: aspect,projectionTangent: CameraSnapshot.tangent),
            center: model.center,aspect: aspect,animatedTextures: !reduceMotion && session?.viewOptions.animatedTextures == true,
            time: reduceMotion ? 0 : now,transparentBackground: true)
        submitted = true
        Task { [weak self] in
            let accepted = await renderer.drawModel(frame,model: ready,onFailure: { [weak self] message in
                Task { @MainActor [weak self] in
                    guard let self,self.token == token,self.renderer === renderer else { return }
                    self.preview?.modelFailed(message,id: token)
                }
            })
            guard let self else { return }
            self.submitted = false
            if accepted,self.token == token,self.renderer === renderer,self.preview?.modelID == token,
               self.preview?.running == false,self.preview?.model != nil,self.preview?.message.isEmpty == true {
                self.drawnSize = size
            }
        }
    }
}
