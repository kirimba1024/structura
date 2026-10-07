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
    private var preparedBrush: BrushSettings?
    private var preparedRenderer: ObjectIdentifier?
    private var captured = false
    private var pointerMotion = PointerMotion()
    private var eventMonitor: Any?
    private var notifications: [NSObjectProtocol] = []
    private var menuActive = false
    private var selectionPress: (point: CGPoint,ray: BlockRay,extending: Bool)?
    private var aiming: Bool { session.lookMode }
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
        gizmo.move = { [weak session] position in
            guard let session else { return }
            if var pose = session.entityTransform.pose(in: session) {
                pose.position = position; session.entityTransform.update(pose,in: session)
            } else {
                guard let editing = session.editing else { return }
                editing.blockTransform.move(BlockPosition(x: Int(position.x.rounded()),y: Int(position.y.rounded()),z: Int(position.z.rounded())),in: editing)
            }
        }
        gizmo.finished = { [weak session] in
            guard let session else { return }
            if session.entityTransform.pose(in: session) != nil { session.entityTransform.finishGesture(in: session) }
            else if let editing = session.editing { editing.blockTransform.finish(in: editing) }
        }
        gizmo.rotate = { [weak session] rotation in
            guard let session else { return }
            if var pose = session.entityTransform.pose(in: session) {
                pose.yaw = rotation.x; pose.pitch = rotation.y; session.entityTransform.update(pose,in: session)
            } else if let editing = session.editing { editing.blockTransform.rotate(Int((rotation.x/90).rounded()),in: editing) }
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(session:)") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        displayLink?.invalidate(); displayLink = nil
        guard let window else { return }
        session.focusScene = { [weak self] in
            guard let self,let window = self.window else { return }
            window.makeFirstResponder(self)
            self.updateInput()
        }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown,.flagsChanged]) { [weak self] event in
            guard let self,event.window === self.window else { return event }
            if event.type == .flagsChanged { self.updateInput(); return event }
            guard !event.modifierFlags.contains(.command) else { return event }
            let editingText = self.window?.firstResponder is NSTextView
            return self.handleWorkspaceKey(with: event,editingText: editingText) ? nil : event
        }
        for name in [NSWindow.didResignKeyNotification,NSApplication.willResignActiveNotification,NSApplication.willTerminateNotification] {
            notifications.append(NotificationCenter.default.addObserver(forName: name,object: nil,queue: .main) { [weak self] _ in
                Task { @MainActor in self?.session.releaseInput(); self?.capturePointer(false) }
            })
        }
        for name in [NSMenu.didBeginTrackingNotification,NSMenu.didEndTrackingNotification] {
            notifications.append(NotificationCenter.default.addObserver(forName: name,object: nil,queue: .main) { [weak self] note in
                let active = note.name == NSMenu.didBeginTrackingNotification
                Task { @MainActor in
                    self?.menuActive = active
                    self?.updateInput()
                }
            })
        }
        window.acceptsMouseMovedEvents = true
        Task { @MainActor [weak self,weak window] in
            guard let self,let window,self.window === window else { return }
            window.makeFirstResponder(self)
        }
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
        guard !session.closing else { return }
        let time = CACurrentMediaTime(), delta = lastFrame == 0 ? 0 : time-lastFrame
        lastFrame = time
        updateInput()
        session.tick(at: time,delta: delta,fast: NSEvent.modifierFlags.contains(.shift))
        guard !session.maps.shown,session.dataEditor == nil,session.toolWorkspace == nil else { return }
        guard !submitting, let renderer = session.renderer else { return }
        submitting = true
        let camera = CameraSnapshot(position: session.camera.position,forward: session.camera.forward,aspect: Float(max(1,bounds.width)/max(1,bounds.height)),inputAt: session.camera.inputAt)
        session.camera.inputAt = nil
        let pose = session.cursorMode && session.editing?.brushModel.pointerTool == .select && session.editing?.isStamping == false ? session.entityTransform.pose(in: session) : nil
        let blocks = session.cursorMode && session.editing?.brushModel.pointerTool == .select && session.editing?.isStamping == false && session.editing?.selectedEntity == nil
        gizmo.update(camera: camera,selection: blocks ? session.editing?.preview?.placement?.selection ?? session.editing?.selection : nil,
            pose: pose,pitch: session.entityTransform.supportsPitch(in: session),blockYaw: Double(session.editing?.blockTransform.turns ?? 0)*90,snap: pose == nil || session.entityTransform.snap)
        updateHover()
        let brush = brushCursor
        if preparedRenderer != ObjectIdentifier(renderer) { preparedRenderer = ObjectIdentifier(renderer); preparedBrush = nil }
        if let brush,preparedBrush != brush.settings {
            preparedBrush = brush.settings
            Task { await renderer.prepareBrush(brush.settings) }
        }
        let planes = session.clipPlanes,options = session.viewOptions
        let guides = options.chunkColumns || options.sectionGrid ? GuideLines(chunks: options.chunkColumns,sections: options.sectionGrid,height: session.heightRange) : nil
        let submission = DrawableFrame(texture: update.drawable.texture,drawable: update.drawable,camera: camera,selection: brush == nil ? session.editing?.overlay : nil,bounds: session.showsBounds ? session.editing?.documentBounds : nil,
                                       hover: brush == nil && session.cursorMode && session.inspection.shape == nil && session.editing?.overlay?.showsBounds != false ? session.hoverBox : nil,brush: brush,auras: brush == nil ? entityAuras : [],pending: pendingSelection,guides: guides,view: options,clip: planes.0,clip2: planes.1,
                                       fog: session.environment.fog(at: camera.position,revision: session.editing?.documentRevision ?? 0,enabled: options.fluidFog))
        Task { await renderer.draw(submission); submitting = false }
    }

    private var pendingSelection: BlockSelection? {
        guard session.cursorMode,session.input.extending || session.editing?.selectionModel.pickingCorner == true,
              let editing = session.editing,editing.brushModel.pointerTool == .select,editing.preview == nil,!editing.isStamping,
              let corner = editing.cornerA,let hover = session.hoverBlock,hover != corner else { return nil }
        return BlockSelection(corner,hover)
    }

    private func updateHover() {
        guard session.cursorMode else { hoverKey = []; session.clearHover(); return }
        let pointer = window.map { convert($0.mouseLocationOutsideOfEventStream,from: nil) }
        let p = session.camera.position
        let key = [p.x,p.y,p.z,session.camera.yaw,session.camera.pitch,pointer.map { Double($0.x) } ?? .nan,pointer.map { Double($0.y) } ?? .nan,Double(session.editing?.documentRevision ?? 0),session.editing?.brushModel.pointerTool == .select ? 0 : 1]
        let modifierKey = key+[session.input.optionHeld ? 1 : 0,session.editing?.isStamping == true ? 1 : 0,session.editing?.placement.followsCursor == true ? 1 : 0,Double(session.editing?.previewTicket ?? 0)]
        guard modifierKey != hoverKey else { return }
        hoverKey = modifierKey
        guard let window,window.isKeyWindow,let pointer,bounds.contains(pointer),pointsAtScene(window.mouseLocationOutsideOfEventStream) else {
            session.clearHover(); return
        }
        let ray = ray(at: window.mouseLocationOutsideOfEventStream)
        session.hover(ray)
        if let ray { session.editing?.trackPlacement(ray) }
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
            CGAssociateMouseAndMouseCursorPosition(0)
            let capturedAt = ProcessInfo.processInfo.systemUptime
            pointerMotion.begin(at: capturedAt)
        } else {
            CGAssociateMouseAndMouseCursorPosition(1)
            pointerMotion.end()
            NSCursor.unhide()
        }
    }

    private func updateInput() {
        let active = window?.isKeyWindow == true && window?.firstResponder === self && session.editing != nil && session.openingStage == nil && !session.maps.shown && session.dataEditor == nil && session.sheet == nil && !menuActive
        if !active,session.input.active { session.releaseInput(); selectionPress = nil }
        var input = session.input
        input.active = active
        input.optionHeld = NSEvent.modifierFlags.contains(.option)
        input.shiftHeld = NSEvent.modifierFlags.contains(.shift)
        if !input.looking { session.camera.keys.removeAll(); session.camera.inputAt = nil }
        if !input.canSelect { session.entityDrag.cancel(); session.editing?.blockTransform.freeze(); selectionPress = nil; session.editing?.cancelStroke(); session.editing?.placement.freezePlacement() }
        if input != session.input { session.input = input }
        capturePointer(input.looking)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            capturePointer(false); session.focusScene = nil
            scheduleInputUpdate()
            if let eventMonitor { NSEvent.removeMonitor(eventMonitor); self.eventMonitor = nil }
            notifications.forEach(NotificationCenter.default.removeObserver)
            notifications.removeAll()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func scrollWheel(with event: NSEvent) {
        guard aiming,!event.hasPreciseScrollingDeltas,event.scrollingDeltaY != 0 else { super.scrollWheel(with: event); return }
        session.camera.speed = event.scrollingDeltaY > 0 ? min(1024,session.camera.speed*2) : max(4,session.camera.speed/2)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: .zero,options: [.activeInKeyWindow,.mouseMoved,.inVisibleRect],owner: self)
        addTrackingArea(tracking); self.tracking = tracking; super.updateTrackingAreas()
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        updateInput()
        guard session.input.canSelect else { return }
        session.input.lastEscape = nil
        guard let ray = ray(at: event.locationInWindow) else { return }
        selectionPress = nil
        if session.editing?.isStamping == true { session.editing?.stamp(ray); return }
        if session.editing?.preview?.isPlacement == true {
            session.editing?.confirmPlacement(ray)
            return
        }
        if session.editing?.brushModel.pointerTool == .select {
            selectionPress = (event.locationInWindow,ray,session.input.extending)
            if !session.input.extending,let editing = session.editing { session.entityDrag.begin(ray,editing: editing,session: session) }
        }
        else { session.entityDrag.cancel(); session.scenePlayer.clear(); session.editing?.beginStroke(ray) }
    }
    override func mouseDragged(with event: NSEvent) {
        if let press = selectionPress,hypot(event.locationInWindow.x-press.point.x,event.locationInWindow.y-press.point.y) > 4 { selectionPress = nil }
        if aiming { mouseMoved(with: event) }
        if session.input.canSelect,let ray = ray(at: event.locationInWindow) {
            if session.editing?.isStamping == true { session.editing?.stamp(ray,spaced: true) }
            else if session.editing?.brushModel.pointerTool == .select,selectionPress == nil { session.entityDrag.move(ray) }
            else { session.editing?.sampleStroke(ray) }
        }
    }
    override func mouseUp(with event: NSEvent) {
        if let press = selectionPress,session.input.canSelect { session.pickTarget(press.ray,extending: press.extending) }
        selectionPress = nil
        session.entityDrag.release()
        if session.input.canSelect { session.editing?.releaseStroke() }
        else { session.editing?.cancelStroke() }
    }
    override func otherMouseDown(with event: NSEvent) {
        guard session.input.canSelect,event.buttonNumber == 2,let ray = ray(at: event.locationInWindow) else { return }
        session.editing?.pickMaterial(ray)
    }
    private var entityAuras: [EntityAura] {
        var result: [EntityAura] = []
        let proposal = session.editing?.preview ?? session.editing?.placement.hint
        if let shape = proposal == nil ? session.editing?.selectionModel.selectedShape : session.editing?.previewShape { result.append(EntityAura(shape: shape,selected: true)) }
        if let shape = session.scenePlayer.selectedShape { result.append(EntityAura(shape: shape,selected: true)) }
        if proposal == nil,session.cursorMode,let shape = session.inspection.shape,session.inspection.entity != session.editing?.selectedEntity {
            result.append(EntityAura(shape: shape,selected: false))
        }
        return result
    }

    private var brushCursor: BrushCursor? {
        guard session.cursorMode,let editing = session.editing,editing.brushModel.pointerTool != .select,!editing.isStamping,
              editing.preview == nil || editing.brushModel.strokeActive,let center = session.hoverBlock else { return nil }
        return BrushCursor(center: center,settings: editing.brushSettings,erase: editing.brushModel.pointerTool == .erase || editing.usesTerrainBrush && editing.brushModel.brushOperation == .lower)
    }

    private func ray(at location: NSPoint?) -> BlockRay? {
        guard bounds.width > 0,bounds.height > 0 else { return nil }
        let point = aiming ? CGPoint(x: bounds.midX,y: bounds.midY) : convert(location ?? .zero,from: nil)
        let camera = CameraSnapshot(position: session.camera.position,forward: session.camera.forward,
                                    aspect: Float(bounds.width/bounds.height),inputAt: nil)
        var ray = camera.ray(x: point.x/bounds.width*2-1,y: point.y/bounds.height*2-1)
        ray.includesFluids = session.input.optionHeld
        ray.terrain = session.editing?.usesTerrainBrush == true
        ray.terrainGuide = session.editing?.exportMaterials?.guide
        ray.visible = session.sceneFilter
        ray.additionalEntities = session.scenePlayer.entity.map { [$0] } ?? []
        if let shapes = session.entityShapes { ray.entityShape = { try await shapes.shape($0) } }
        return ray
    }
    override func rightMouseDown(with event: NSEvent) {
        session.entityDrag.cancel()
        selectionPress = nil; session.clearHover(); session.editing?.cancelStroke(); session.editing?.placement.freezePlacement()
        window?.makeFirstResponder(self); session.input.rightButtonHeld = true; updateInput()
    }
    override func rightMouseUp(with event: NSEvent) { session.input.rightButtonHeld = false; updateInput() }
    override func mouseMoved(with event: NSEvent) {
        guard session.input.active else { return }
        if aiming,captured,pointerMotion.accept(event.timestamp,dx: event.deltaX,dy: event.deltaY) {
            session.camera.turn(dx: event.deltaX,dy: event.deltaY,time: CACurrentMediaTime())
        }
        if session.input.canSelect,let ray = ray(at: event.locationInWindow) { session.editing?.trackPlacement(ray) }
    }
    override func rightMouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || session.sheet != nil || menuActive { super.keyDown(with: event); return }
        if handleWorkspaceKey(with: event) { return }
        guard !session.maps.shown,session.dataEditor == nil,session.toolWorkspace == nil else { return }
        switch event.keyCode {
        case ViewportKey.tab: if !event.isARepeat { session.toggleLook(); updateInput() }
        case ViewportKey.faster: session.camera.speed = min(1024,session.camera.speed*2)
        case ViewportKey.slower: session.camera.speed = max(4,session.camera.speed/2)
        case ViewportKey.enter,ViewportKey.keypadEnter: if session.input.canSelect { EditorCommand.apply.perform(in: session.editing) }
        case ViewportKey.backspace,ViewportKey.delete: if session.input.canSelect,!event.isARepeat { EditorCommand.delete.perform(in: session.editing) }
        case ViewportKey.f: if !event.isARepeat { session.frameSelection() }
        case ViewportKey.sample: if session.input.canSelect,!event.isARepeat,let ray = ray(at: window?.mouseLocationOutsideOfEventStream) { session.editing?.pickMaterial(ray) }
        case ViewportKey.cornerA,ViewportKey.cornerB:
            if session.input.canSelect,!event.isARepeat {
                let p = session.camera.position
                session.editing?.setCorner(BlockPosition(x: Int(floor(p.x)),y: Int(floor(p.y)),z: Int(floor(p.z))),second: event.keyCode == ViewportKey.cornerB)
            }
        default: if aiming { session.camera.keys.insert(event.keyCode) }
        }
        session.camera.inputAt = CACurrentMediaTime()
    }
    override func keyUp(with event: NSEvent) { session.camera.keys.remove(event.keyCode) }

    func handleWorkspaceKey(with event: NSEvent,editingText: Bool = false) -> Bool {
        guard session.sheet == nil,!menuActive else { return false }
        if event.keyCode != ViewportKey.escape { session.input.lastEscape = nil }
        switch event.keyCode {
        case ViewportKey.escape:
            guard !event.isARepeat else { return true }
            selectionPress = nil
            if session.cancelGhost() { return true }
            if session.dataEditor != nil { session.closeDataEditor() }
            else if session.toolWorkspace != nil { session.closeTools() }
            else if session.maps.shown { session.toggleMap() }
            else {
                session.entityDrag.cancel()
                if session.input.escape(at: event.timestamp) { session.requestExit() }
                else { session.startLooking() }
            }
        case ViewportKey.map:
            guard !editingText,session.editing != nil else { return false }
            if !event.isARepeat { session.toggleMap() }
        case ViewportKey.f:
            guard session.maps.shown,!editingText else { return false }
            if !event.isARepeat { session.maps.centerOnCamera() }
        case ViewportKey.console:
            guard !session.maps.shown,event.modifierFlags.contains(.shift) else { return false }
            if !event.isARepeat { session.startLooking() }
        default: return false
        }
        return true
    }
    override func becomeFirstResponder() -> Bool { hoverKey = []; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool {
        selectionPress = nil
        capturePointer(false)
        scheduleInputUpdate()
        return super.resignFirstResponder()
    }

    private func scheduleInputUpdate() {
        Task { @MainActor [weak self] in self?.updateInput() }
    }
}

struct ViewportHost: NSViewRepresentable {
    let session: EditorSession
    func makeNSView(context: Context) -> MetalViewport { MetalViewport(session: session) }
    func updateNSView(_ nsView: MetalViewport, context: Context) {}
}
