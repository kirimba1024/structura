import AppKit
import Metal
import QuartzCore
import SwiftUI

@MainActor final class MetalViewport: NSView, @preconcurrency CAMetalDisplayLinkDelegate {
    let session: EditorSession
    private let metalLayer = CAMetalLayer()
    private var displayLink: CAMetalDisplayLink?
    private var lastFrame = 0.0
    private var submitting = false
    private var tracking: NSTrackingArea?
    override var acceptsFirstResponder: Bool { true }

    init(session: EditorSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true; layer = metalLayer
        metalLayer.device = session.device; metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = false; metalLayer.displaySyncEnabled = true
        metalLayer.maximumDrawableCount = 3; metalLayer.isOpaque = true
    }
    required init?(coder: NSCoder) { fatalError("Use init(session:)") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        displayLink?.invalidate(); displayLink = nil
        guard let window else { return }
        window.acceptsMouseMovedEvents = true; window.makeFirstResponder(self)
        let link = CAMetalDisplayLink(metalLayer: metalLayer)
        link.delegate = self
        link.preferredFrameLatency = 2
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30,maximum: Float(window.screen?.maximumFramesPerSecond ?? 60),preferred: Float(window.screen?.maximumFramesPerSecond ?? 60))
        link.add(to: .main,forMode: .common); displayLink = link
        resizeDrawable()
    }

    override func layout() { super.layout(); resizeDrawable() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resizeDrawable() }
    private func resizeDrawable() {
        let scale = window?.backingScaleFactor ?? 1
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1,bounds.width*scale),height: max(1,bounds.height*scale))
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let time = CACurrentMediaTime(), delta = lastFrame == 0 ? 0 : time-lastFrame
        lastFrame = time
        if window?.isKeyWindow != true { session.camera.keys.removeAll(); session.camera.looking = false; session.lookMode = false }
        session.tick(at: time,delta: delta,fast: NSEvent.modifierFlags.contains(.shift))
        guard !submitting, let renderer = session.renderer else { return }
        submitting = true
        let camera = CameraSnapshot(position: session.camera.position,forward: session.camera.forward,aspect: Float(max(1,bounds.width)/max(1,bounds.height)),inputAt: session.camera.inputAt)
        session.camera.inputAt = nil
        let submission = DrawableFrame(drawable: update.drawable,camera: camera)
        Task { await renderer.draw(submission); submitting = false }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: .zero,options: [.activeInKeyWindow,.mouseMoved,.inVisibleRect],owner: self)
        addTrackingArea(tracking); self.tracking = tracking; super.updateTrackingAreas()
    }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func rightMouseDown(with event: NSEvent) { window?.makeFirstResponder(self); session.camera.looking = true; session.lookMode = true }
    override func rightMouseUp(with event: NSEvent) { session.camera.looking = false; session.lookMode = false }
    override func mouseMoved(with event: NSEvent) {
        if session.camera.looking { session.camera.turn(dx: event.deltaX,dy: event.deltaY,time: CACurrentMediaTime()) }
    }
    override func rightMouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { super.keyDown(with: event); return }
        switch event.keyCode {
        case 48: if !event.isARepeat { session.camera.looking.toggle(); session.lookMode = session.camera.looking }
        case 53: session.camera.keys.removeAll(); session.camera.looking = false; session.lookMode = false
        case 24: session.camera.speed = min(1024,session.camera.speed*2)
        case 27: session.camera.speed = max(4,session.camera.speed/2)
        default: session.camera.keys.insert(event.keyCode)
        }
        session.camera.inputAt = CACurrentMediaTime()
    }
    override func keyUp(with event: NSEvent) { session.camera.keys.remove(event.keyCode) }
    override func resignFirstResponder() -> Bool { session.camera.keys.removeAll(); session.camera.looking = false; session.lookMode = false; return super.resignFirstResponder() }
}

struct ViewportHost: NSViewRepresentable {
    let session: EditorSession
    func makeNSView(context: Context) -> MetalViewport { MetalViewport(session: session) }
    func updateNSView(_ nsView: MetalViewport, context: Context) {}
}
