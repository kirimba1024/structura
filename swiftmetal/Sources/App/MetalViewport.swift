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
    private let gizmo = PlacementGizmo()
    private var hoverKey: [Double] = []
    private var captured = false
    private var capturedAt: TimeInterval = 0
    private var aiming: Bool { session.camera.looking && !NSEvent.modifierFlags.contains(.option) }
    override var acceptsFirstResponder: Bool { true }

    init(session: EditorSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(metalLayer)
        metalLayer.device = session.device; metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = false; metalLayer.displaySyncEnabled = true
        metalLayer.maximumDrawableCount = 3; metalLayer.isOpaque = true
        gizmo.wantsLayer = true; addSubview(gizmo)
        gizmo.move = { [weak session] point in session?.editing?.freezePlacement(); session?.editing?.movePreview(to: point) }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,object: nil,queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.capturePointer(false) }
        }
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
        CATransaction.begin(); CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1,bounds.width*scale),height: max(1,bounds.height*scale))
        CATransaction.commit()
        if gizmo.frame != bounds { gizmo.frame = bounds }
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let time = CACurrentMediaTime(), delta = lastFrame == 0 ? 0 : time-lastFrame
        lastFrame = time
        if window?.isKeyWindow != true { session.releaseInput() }
        capturePointer(aiming && window?.isKeyWindow == true)
        session.tick(at: time,delta: delta,fast: NSEvent.modifierFlags.contains(.shift))
        guard !submitting, let renderer = session.renderer else { return }
        submitting = true
        let camera = CameraSnapshot(position: session.camera.position,forward: session.camera.forward,aspect: Float(max(1,bounds.width)/max(1,bounds.height)),inputAt: session.camera.inputAt)
        session.camera.inputAt = nil
        gizmo.update(camera: camera,selection: session.editing?.preview?.clipboard == nil ? nil : session.editing?.preview?.selection)
        updateHover()
        let planes = session.clipPlanes,options = session.viewOptions
        let guides = options.chunkColumns || options.sectionGrid ? GuideLines(chunks: options.chunkColumns,sections: options.sectionGrid,height: session.heightRange) : nil
        let submission = DrawableFrame(drawable: update.drawable,camera: camera,selection: session.editing?.overlay,bounds: session.showsBounds ? session.editing?.documentBounds : nil,
                                       hover: session.hoverBox,pending: pendingSelection,guides: guides,view: options,clip: planes.0,clip2: planes.1)
        Task { await renderer.draw(submission); submitting = false }
    }

    private var pendingSelection: BlockSelection? {
        guard let editing = session.editing,editing.pointerTool == .select,editing.pickingSecond,editing.cornerB == nil,editing.preview == nil,
              let corner = editing.cornerA,let hover = session.hoverBlock,hover != corner else { return nil }
        return BlockSelection(corner,hover)
    }

    private func updateHover() {
        let looking = aiming
        let pointer = looking ? CGPoint(x: bounds.midX,y: bounds.midY) : window.map { convert($0.mouseLocationOutsideOfEventStream,from: nil) }
        let p = session.camera.position
        let key = [p.x,p.y,p.z,session.camera.yaw,session.camera.pitch,pointer.map { Double($0.x) } ?? .nan,pointer.map { Double($0.y) } ?? .nan]
        guard key != hoverKey else { return }
        hoverKey = key
        guard let window,window.isKeyWindow,let pointer,bounds.contains(pointer),looking || pointsAtScene(window.mouseLocationOutsideOfEventStream) else {
            session.clearHover(); return
        }
        session.hover(ray(at: looking ? nil : window.mouseLocationOutsideOfEventStream))
    }

    private func pointsAtScene(_ location: NSPoint) -> Bool {
        guard let root = window?.contentView,let hit = root.hitTest(root.convert(location,from: nil)) else { return false }
        return hit === self || hit.isDescendant(of: self)
    }

    private func capturePointer(_ wanted: Bool) {
        guard wanted != captured else { return }
        captured = wanted
        if wanted {
            NSCursor.hide()
            if let window,let screen = window.screen ?? NSScreen.screens.first {
                let center = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX,y: bounds.midY),to: nil))
                let top = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
                CGWarpMouseCursorPosition(CGPoint(x: center.x,y: top-center.y))
            }
            CGAssociateMouseAndMouseCursorPosition(0)
            capturedAt = ProcessInfo.processInfo.systemUptime
        } else {
            CGAssociateMouseAndMouseCursorPosition(1); NSCursor.unhide()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { capturePointer(false) }
        super.viewWillMove(toWindow: newWindow)
    }

    override func scrollWheel(with event: NSEvent) {
        guard session.camera.looking,!event.hasPreciseScrollingDeltas,event.scrollingDeltaY != 0 else { super.scrollWheel(with: event); return }
        session.camera.speed = event.scrollingDeltaY > 0 ? min(1024,session.camera.speed*2) : max(4,session.camera.speed/2)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: .zero,options: [.activeInKeyWindow,.mouseMoved,.inVisibleRect],owner: self)
        addTrackingArea(tracking); self.tracking = tracking; super.updateTrackingAreas()
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let ray = ray(at: event.locationInWindow) else { return }
        if session.editing?.followsCursor == true { session.editing?.freezePlacement(); return }
        if session.editing?.pointerTool == .select { session.editing?.pick(ray,restart: event.modifierFlags.contains(.shift)) }
        else { session.editing?.beginStroke(ray) }
    }
    override func mouseDragged(with event: NSEvent) {
        if let ray = ray(at: event.locationInWindow) { session.editing?.sampleStroke(ray) }
    }
    override func mouseUp(with event: NSEvent) { session.editing?.releaseStroke() }
    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2,let ray = ray(at: event.locationInWindow) else { return }
        session.editing?.pickMaterial(ray)
    }
    private func ray(at location: NSPoint?) -> BlockRay? {
        guard bounds.width > 0,bounds.height > 0 else { return nil }
        let point = aiming ? CGPoint(x: bounds.midX,y: bounds.midY) : convert(location ?? .zero,from: nil)
        let camera = CameraSnapshot(position: session.camera.position,forward: session.camera.forward,
                                    aspect: Float(bounds.width/bounds.height),inputAt: nil)
        var ray = camera.ray(x: point.x/bounds.width*2-1,y: point.y/bounds.height*2-1)
        ray.visible = session.sceneFilter
        return ray
    }
    override func rightMouseDown(with event: NSEvent) { window?.makeFirstResponder(self); session.camera.looking = true; session.lookMode = true }
    override func rightMouseUp(with event: NSEvent) { session.camera.looking = false; session.lookMode = false }
    override func mouseMoved(with event: NSEvent) {
        if aiming,event.timestamp > capturedAt { session.camera.turn(dx: event.deltaX,dy: event.deltaY,time: CACurrentMediaTime()) }
        if let ray = ray(at: event.locationInWindow) { session.editing?.trackPlacement(ray) }
    }
    override func rightMouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { super.keyDown(with: event); return }
        switch event.keyCode {
        case 48: if !event.isARepeat { session.camera.looking.toggle(); session.lookMode = session.camera.looking }
        case 53: session.releaseInput(); session.editing?.cancel()
        case 24: session.camera.speed = min(1024,session.camera.speed*2)
        case 27: session.camera.speed = max(4,session.camera.speed/2)
        case 36,76: session.editing?.apply()
        case 46: if !event.isARepeat { session.toggleMap() }
        case 3: if !event.isARepeat { session.frameSelection() }
        case 34: if !event.isARepeat,let ray = ray(at: window?.mouseLocationOutsideOfEventStream) { session.editing?.pickMaterial(ray) }
        default: session.camera.keys.insert(event.keyCode)
        }
        session.camera.inputAt = CACurrentMediaTime()
    }
    override func keyUp(with event: NSEvent) { session.camera.keys.remove(event.keyCode) }
    override func resignFirstResponder() -> Bool { session.releaseInput(); return super.resignFirstResponder() }
}

struct ViewportHost: NSViewRepresentable {
    let session: EditorSession
    func makeNSView(context: Context) -> MetalViewport { MetalViewport(session: session) }
    func updateNSView(_ nsView: MetalViewport, context: Context) {}
}
