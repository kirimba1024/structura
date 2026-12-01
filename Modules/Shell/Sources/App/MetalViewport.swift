import AppKit
import Assets
import Diagnostics
import Document
import Editing
import Inspection
import MapsCore
import Meshing
import Metal
import PixelUI
import QuartzCore
import Rendering
import SwiftUI
import Voxel
import WorldModel

struct HoverKey: Equatable {
    enum Target: Equatable {
        case inspect(PointerTool)
        case stamp(UUID, blocks: Bool, creatures: Bool)
        case placement(UUID, anchor: BlockPosition)
        case assembly(UUID, revision: UInt64)

        var tracksPlacement: Bool {
            switch self {
            case .stamp, .placement: true
            case .inspect, .assembly: false
            }
        }
    }

    var camera: CameraPresentation
    var pointer: CGPoint
    let revision: UInt64
    let target: Target
    let option: Bool
    var inputRevision: UInt64 = 0
    var materials: UUID? = nil
    var playerRevision: UInt64 = 0
    var clip = SIMD4<Float>.zero
    var clip2 = SIMD4<Float>.zero
    var brushInput: BrushEditInput? = nil
    var brush: BrushSettings? = nil
    var terrainInput: TerrainBrushInput? = nil
    var planeY: Int? = nil
    var showsCreatures = true
    var viewportBounds = CGRect.zero
}

struct ViewportHoverCadence {
    enum Decision: Equatable { case unchanged, deferred, ready }

    private(set) var key: HoverKey?
    private var nextUpdate: ContinuousClock.Instant?

    mutating func update(_ next: HoverKey, at time: ContinuousClock.Instant) -> Decision {
        guard next != key else { return .unchanged }
        if !next.target.tracksPlacement, let key, let nextUpdate, time < nextUpdate {
            var settings = next
            settings.camera = key.camera
            settings.pointer = key.pointer
            guard settings != key else { return .deferred }
        }
        key = next
        nextUpdate = time.advanced(by: SceneInspection.updateInterval)
        return .ready
    }

    mutating func reset() {
        key = nil
        nextUpdate = nil
    }
}

private struct SceneBackdropState: Equatable {
    let renderer: ObjectIdentifier
    let navigation: UInt64
    let revision: UInt64
    let preview: UInt64
    let presentation: UInt64?
    let volume: UUID?
    let presentationBuffer: ObjectIdentifier?
    let acceptedPreview: UInt64?
    let isolationBuffer: ObjectIdentifier?
    let player: UInt64
    let camera: CameraPresentation
    let pixels: SIMD2<Int>
    let options: ViewOptions
    let environment: WorldEnvironment?
    let cameraEnvironment: UInt64
    let effectPlayback: UInt64
    let clip: SIMD4<Float>
    let clip2: SIMD4<Float>
    let terrain: Double
}

@MainActor final class MetalViewport: NSView {
    let session: DocumentSession
    private let surface = MetalSurface()
    private var metalLayer: CAMetalLayer { surface.layer }
    private var backdropState: SceneBackdropState?
    private var presentationID: UUID?
    private let submitting = MetalFrameGate()
    private var tracking: NSTrackingArea?
    let gizmo = PlacementGizmo()
    let selectionHandles = SelectionBoundsHandles()
    let cornerLabels = SelectionCornerLabels()
    private var gizmoRotation = GridOrientation.identity
    private var gizmoExpanding = false
    private var restoreGizmo: (() -> Void)?
    let trackpadRotation = TrackpadRotationSession()
    private var gizmoCamera: CameraSnapshot?
    private var hoverCadence = ViewportHoverCadence()
    private var preparedBrush: BrushSettings?
    private var preparedRenderer: ObjectIdentifier?
    private var visibleEffects: (renderer: ObjectIdentifier, visible: Bool)?
    private(set) var captured = false
    private var pointerMotion = PointerMotion()
    private var eventMonitor: Any?
    private var notifications: [NSObjectProtocol] = []
    private var menuActive = false
    private var selectionPress: (point: CGPoint, ray: BlockRay, extending: Bool, placement: Bool)?
    private var selectionClick: (point: CGPoint, revision: UInt64)?
    private var selectionContextPress: (point: CGPoint, revision: UInt64, target: SelectionInspectorTarget)?
    private var pointerPressRevision: UInt64?
    private var inputRevision: UInt64 = 0
    private var gizmoInputRevision: UInt64?
    private var boundsInputRevision: UInt64?
    private var rotationInputRevision: UInt64?
    private var gizmoTarget: PlacementGizmo.Target? {
        session.editing.map {
            PlacementGizmo.Target(document: ObjectIdentifier($0), selection: $0.selectionModel.targetVersion, player: session.scenePlayer.selected?.id)
        }
    }
    private var aiming: Bool { session.lookMode }
    private var ownsInput: Bool { session.inputViewport === self }
    override var acceptsFirstResponder: Bool { true }

    init(session: DocumentSession) {
        self.session = session
        super.init(frame: .zero)
        surface.install(in: self, device: session.device, frameSlots: RenderingResources.frameSlots, framebufferOnly: false)
        gizmo.wantsLayer = true
        addSubview(gizmo)
        addSubview(cornerLabels)
        selectionHandles.wantsLayer = true
        addSubview(selectionHandles)
        cornerLabels.blocked = { [weak gizmo] point in gizmo?.hitTest(point) != nil }
        selectionHandles.edgeSelected = { [weak gizmo] axis, pivot in gizmo?.selectAxis(axis, pivot: pivot) }
        selectionHandles.acceptsSelection = { [weak self, weak session] target, a, b in
            guard let self, let session, session.cursorMode, let editing = session.editing, target == gizmoTarget else { return false }
            if session.toolWorkspace == .bounds {
                return editing.currentStructureBounds != nil && editing.structureBoundsEditor.bounds == BlockSelection(a, b)
                    && !editing.busy && !editing.fileBusy && session.canManipulateScene
                    && (boundsInputRevision == nil || boundsInputRevision == session.sceneInputRevision)
            }
            return editing.cornerA == a && editing.cornerB == b && !editing.busy && editing.preview == nil && session.canPickScene
                && (boundsInputRevision == nil || boundsInputRevision == session.sceneInputRevision)
        }
        selectionHandles.blocksHit = { [weak session] _ in session?.toolWorkspace != .bounds && session?.input.extending == true }
        selectionHandles.blocksEdgeHit = { [weak gizmo] point in gizmo?.hitTest(point) != nil }
        selectionHandles.allowsStructureTrim = { [weak session] in session?.editing?.structureBoundsEditor.trimming == true }
        selectionHandles.started = { [weak self, weak session] in
            self?.surface.interact()
            self?.boundsInputRevision = session?.sceneInputRevision
            session?.startSelecting()
        }
        selectionHandles.resized = { [weak self, weak session] a, b in
            guard let self, let session, boundsInputRevision == session.sceneInputRevision, let editing = session.editing else { return }
            if session.toolWorkspace == .bounds {
                guard session.canManipulateScene else { return }
                editing.proposeStructureBounds(BlockSelection(a, b), accepting: true)
            } else {
                guard session.canPickScene else { return }
                editing.resizeSelection(a: a, b: b)
            }
            if let camera = gizmoCamera { updateGizmo(camera: camera) }
        }
        gizmo.acceptsTarget = { [weak self] target in
            guard let self, let current = gizmoTarget, session.editing?.busy == false else { return false }
            if let editing = session.editing, editing.selectedGroup != nil, editing.groupMoveUnavailable != nil { return false }
            return target == current && session.canManipulateScene && (gizmoInputRevision == nil || gizmoInputRevision == session.sceneInputRevision)
        }
        gizmo.started = { [weak self, weak session] in
            guard let self, let session, let editing = session.editing else { return }
            surface.interact()
            gizmoInputRevision = session.sceneInputRevision
            gizmoExpanding = gizmo.isExpanding
            trackpadRotation.cancel()
            selectionHandles.cancelGesture()
            gizmoRotation = editing.blockTransform.rotation
            let preview = editing.previewHistoryState
            let restoreEntity = session.entityTransform.checkpoint(in: session)
            restoreGizmo = { [weak editing] in
                guard let editing else { return }
                editing.cancelGroupMovement()
                restoreEntity()
                editing.restorePreviewHistory(preview)
            }
            session.startSelecting()
        }
        gizmo.cancelled = { [weak self] in
            guard let self else { return }
            if gizmoInputRevision == session.sceneInputRevision { restoreGizmo?() }
            restoreGizmo = nil
        }
        gizmo.move = { [weak self, weak session] axis, position in
            guard let self, let session, gizmoInputRevision == session.sceneInputRevision, session.canManipulateScene, session.input.canSelect,
                session.sheet == nil
            else { return }
            if let editing = session.editing, editing.displayedGroup != nil {
                editing.moveEntityGroup(to: BlockPosition(x: Int(position.x.rounded()), y: Int(position.y.rounded()), z: Int(position.z.rounded())))
            } else if var pose = session.entityTransform.pose(in: session) {
                pose.position[axis.index] = position[axis.index]
                session.entityTransform.update(pose, in: session, snappingAlong: axis, continuousMove: true)
            } else {
                guard let editing = session.editing else { return }
                editing.blockTransform.move(
                    BlockPosition(x: Int(position.x.rounded()), y: Int(position.y.rounded()), z: Int(position.z.rounded())), in: editing)
            }
        }
        gizmo.expand = { [weak self, weak session] axis, distance in
            guard let self, let session, gizmoInputRevision == session.sceneInputRevision, session.canManipulateScene, session.input.canSelect,
                session.sheet == nil,
                session.scenePlayer.selected == nil, let editing = session.editing
            else { return }
            editing.blockTransform.expand(along: axis, by: distance, in: editing)
        }
        gizmo.finished = { [weak self, weak session] in
            self?.restoreGizmo = nil
            guard let self, let session, gizmoInputRevision == session.sceneInputRevision, session.canManipulateScene, session.input.canSelect,
                session.sheet == nil
            else { return }
            if gizmoExpanding, let editing = session.editing {
                editing.blockTransform.finish(in: editing)
                gizmoExpanding = false
            } else if let editing = session.editing, editing.displayedGroup != nil {
                editing.finishEntityGroupMove()
            } else if session.entityTransform.pose(in: session) != nil {
                session.entityTransform.finishGesture(in: session)
            } else if let editing = session.editing {
                editing.blockTransform.finish(in: editing)
            }
        }
        gizmo.rotate = { [weak self, weak session] rotation in
            guard let self, let session, gizmoInputRevision == session.sceneInputRevision, session.canManipulateScene, session.input.canSelect,
                session.sheet == nil
            else { return }
            if var pose = session.entityTransform.pose(in: session) {
                pose.yaw = rotation.x
                pose.pitch = rotation.y
                session.entityTransform.update(pose, in: session)
            }
        }
        gizmo.rotateBlocks = { [weak self, weak session] axis, quarters in
            guard let self, let session, gizmoInputRevision == session.sceneInputRevision, session.canManipulateScene, session.input.canSelect,
                session.sheet == nil, let editing = session.editing
            else { return }
            if session.entityTransform.attachment(in: session) != nil {
                session.entityTransform.turn(axis, quarters: quarters, in: session)
            } else {
                editing.blockTransform.rotate(around: axis, quarters: quarters, from: gizmoRotation, in: editing)
            }
        }
        gizmo.rotateAtPivot = { [weak self, weak session] axis, quarters, pivot in
            guard let self, let session, gizmoInputRevision == session.sceneInputRevision, session.canManipulateScene,
                let editing = session.editing
            else { return }
            editing.blockTransform.turn(around: axis, quarters: quarters, pivot: pivot, in: editing)
        }
        gizmo.mirrorBlocks = { [weak self, weak session] axis in
            guard let self, let session, gizmoInputRevision == session.sceneInputRevision, session.canManipulateScene,
                let editing = session.editing
            else { return }
            editing.blockTransform.mirror(around: axis, in: editing)
        }
        trackpadRotation.invalidated = { [weak self] in self?.surface.requestFrame() }
        trackpadRotation.aligned = { [weak self] in
            guard self?.window != nil else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(session:)") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hoverCadence.reset()
        presentationID = nil
        surface.disconnect()
        guard let window else { return }
        session.inputViewport?.capturePointer(false)
        session.inputViewport = self
        session.focusScene = { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
            self.updateInput()
        }
        session.cancelSceneGesture = { [weak self] in
            _ = self?.cancelTransientInteraction()
            self?.capturePointer(false)
        }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.ownsInput, let window = self.window else { return event }
            let workspaceKey = event.keyCode == ViewportKey.tab || event.keyCode == ViewportKey.escape
            let belongs =
                event.window === window
                || workspaceKey && window.isMainWindow && window.attachedSheet == nil && event.window?.canBecomeMain == false && !(event.window is NSSavePanel)
            guard belongs else { return event }
            if event.type == .flagsChanged {
                self.updateInput()
                return event
            }
            let editingText = event.window?.firstResponder is NSTextView
            return self.handleWorkspaceKey(with: event, editingText: editingText) ? nil : event
        }
        for name in [NSWindow.didResignKeyNotification, NSApplication.willResignActiveNotification, NSApplication.willTerminateNotification] {
            notifications.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                    let applicationEvent = notification.name != NSWindow.didResignKeyNotification
                    let source = notification.object as? NSWindow
                    Task { @MainActor in
                        guard let self, self.ownsInput, let window = self.window, applicationEvent || source === window else { return }
                        self.clearViewportHover()
                        self.session.releaseInput()
                        self.trackpadRotation.cancel()
                        self.gizmo.cancelGesture()
                        self.selectionHandles.cancelGesture()
                        self.capturePointer(false)
                    }
                })
        }
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            notifications.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    let active = note.name == NSMenu.didBeginTrackingNotification
                    Task { @MainActor in
                        guard let self, self.ownsInput else { return }
                        self.menuActive = active
                        if active { self.clearViewportHover() }
                        self.updateInput()
                    }
                })
        }
        window.acceptsMouseMovedEvents = true
        Task { @MainActor [weak self, weak window] in
            guard let self, self.ownsInput, let window, self.window === window else { return }
            window.makeFirstResponder(self)
        }
        surface.connect(activity: { [weak self] in self?.frameActivity ?? .paused }, draw: { [weak self] in self?.displayFrame($0) })
        resizeDrawable()
    }

    override func layout() {
        super.layout()
        resizeDrawable()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resizeDrawable()
    }
    private func resizeDrawable() {
        if session.sceneViewportSize != bounds.size { session.sceneViewportSize = bounds.size }
        surface.resize()
        if gizmo.frame != bounds { gizmo.frame = bounds }
        if selectionHandles.frame != bounds { selectionHandles.frame = bounds }
        if cornerLabels.frame != bounds { cornerLabels.frame = bounds }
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
        guard !session.closing, !session.maps.shown, !session.atlasShown else { return .paused }
        let editing = session.editing
        guard editing != nil || session.isJigsawWorkspace && session.renderer != nil else { return .paused }
        if session.isFlying || session.lookMode { return .interactive }
        _ = editing?.documentRevision
        _ = editing?.previewTicket
        _ = editing?.entityMotionOffset
        _ = editing?.presentedPreview?.generation
        _ = editing?.presentedPreview?.acceptedRevision
        _ = editing?.isolatedTerrain
        _ = editing?.isolatedStrokeFeedback
        _ = editing?.roomVolumeOverlay?.id
        if editing?.usesTerrainBrush == true {
            _ = editing?.terrainHoverInput
            _ = editing?.terrainHoverOutline?.id
        }
        _ = editing?.selection
        _ = editing?.schematicExpansion
        _ = editing?.strokeOutline?.id
        _ = editing?.brushCursorTarget
        _ = editing?.structureBoundsEditor.draft
        if session.toolWorkspace == .bounds {
            _ = editing?.currentStructureBounds
            _ = editing?.structureBoundsEditor.trimming
            _ = session.sceneOverlayExclusions
        }
        _ = session.scenePlayer.revision
        _ = session.sceneInputRevision
        _ = session.hoverBox
        if session.isJigsawAssembly { _ = session.application.jigsaw.revision }
        _ = session.effectPlayback.revision
        _ = session.sceneEnvironment
        _ = session.environment.revision
        _ = session.clipPlanes
        _ = session.progress
        _ = session.camera
        if !session.camera.keys.isEmpty || gizmo.isDragging || selectionHandles.isDragging || session.entityDrag.isDragging {
            return .interactive
        }
        let options = session.sceneViewOptions
        let effectAnimation =
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && options.effectPreviews != false && !session.effectPlayback.paused
            && visibleEffects?.renderer == session.renderer.map(ObjectIdentifier.init) && visibleEffects?.visible == true
        let animated =
            options.animatedTextures || options.effectiveWeather != .clear || options.clouds != false
            || effectAnimation
        return session.showsScene && animated ? .animation : .onDemand
    }

    private func displayFrame(_ update: CAMetalDisplayLink.Update) {
        guard !session.closing else { return }
        let time = CACurrentMediaTime()
        updateInput()
        let inputEnd = CACurrentMediaTime()
        session.tick(at: time, delta: surface.frameSeconds, fast: NSEvent.modifierFlags.contains(.shift))
        let tickEnd = CACurrentMediaTime()
        guard !session.maps.shown, !session.atlasShown else {
            presentationID = nil
            return
        }
        guard let renderer = session.renderer else { return }
        guard submitting.begin() else {
            Task { await renderer.missedFrameRequest() }
            return
        }
        let camera = CameraSnapshot(
            position: session.camera.position, forward: session.camera.forward, aspect: Float(max(1, bounds.width) / max(1, bounds.height)),
            inputAt: session.camera.inputAt)
        session.camera.inputAt = nil
        updateGizmo(camera: camera)
        let gizmoEnd = CACurrentMediaTime()
        updateHover()
        let hoverEnd = CACurrentMediaTime()
        let brush = brushCursor
        if preparedRenderer != ObjectIdentifier(renderer) {
            preparedRenderer = ObjectIdentifier(renderer)
            preparedBrush = nil
        }
        if let brush, preparedBrush != brush.settings {
            preparedBrush = brush.settings
            Task { await renderer.prepareBrush(brush.settings) }
        }
        guard var submission = presentationFrame(texture: update.drawable.texture, drawable: update.drawable, camera: camera) else {
            if submitting.finish() { surface.invalidate() }
            return
        }
        submission.requestedAt = CACurrentMediaTime()
        submission.callbackAt = time
        submission.requestInterval = surface.requestMilliseconds
        submission.displayDeadline = update.targetTimestamp
        submission.targetPresentationAt = update.targetPresentationTimestamp
        submission.viewportStages = SIMD4((inputEnd - time) * 1000, (tickEnd - inputEnd) * 1000, (gizmoEnd - tickEnd) * 1000, (hoverEnd - gizmoEnd) * 1000)
        let submitting = submitting
        submission.encoded = { [weak self] in
            guard submitting.finish() else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.session.closing else { return }
                self.surface.invalidate()
            }
        }
        Task { [weak self] in
            await renderer.draw(submission)
            await self?.updateEffectActivity(from: renderer)
        }
    }

    func updateEffectActivity(from renderer: MetalRenderer) async {
        let visible = await renderer.hasVisibleEffects
        guard !session.closing, session.renderer === renderer else { return }
        let identity = ObjectIdentifier(renderer)
        guard visibleEffects?.renderer != identity || visibleEffects?.visible != visible else { return }
        visibleEffects = (identity, visible)
        surface.invalidate()
    }

    func presentationFrame(texture: any MTLTexture, drawable: (any CAMetalDrawable)? = nil, camera: CameraSnapshot) -> DrawableFrame? {
        guard !session.closing, !session.maps.shown, !session.atlasShown, let renderer = session.renderer else {
            backdropState = nil
            presentationID = nil
            return nil
        }
        if session.showsScene {
            backdropState = nil
        } else {
            let planes = session.clipPlanes
            let editing = session.editing
            let state = SceneBackdropState(
                renderer: ObjectIdentifier(renderer), navigation: session.workspaceRevision,
                revision: editing?.documentRevision ?? 0, preview: editing?.previewTicket ?? 0, presentation: editing?.presentedPreview?.generation,
                volume: editing?.roomVolumeOverlay?.id,
                presentationBuffer: editing?.presentedPreview?.render?.identity,
                acceptedPreview: editing?.presentedPreview?.acceptedRevision, isolationBuffer: editing?.isolatedTerrain.map(ObjectIdentifier.init),
                player: session.scenePlayer.revision, camera: session.cameraPresentation, pixels: SIMD2(texture.width, texture.height),
                options: session.sceneViewOptions, environment: session.sceneEnvironment, cameraEnvironment: session.environment.revision,
                effectPlayback: session.effectPlayback.revision,
                clip: planes.0, clip2: planes.1,
                terrain: session.progress)
            guard state != backdropState else {
                presentationID = nil
                return nil
            }
            backdropState = state
        }
        if presentationID == nil { presentationID = UUID() }
        var frame = sceneFrame(texture: texture, drawable: drawable, camera: camera)
        frame.presentationID = presentationID
        frame.retry = { [weak self, weak renderer = session.renderer] in
            Task { @MainActor [weak self, weak renderer] in
                guard let self, let renderer, !self.session.closing, self.session.renderer === renderer else { return }
                self.backdropState = nil
                self.surface.invalidate()
            }
        }
        return frame
    }

    func updateGizmo(camera: CameraSnapshot) {
        gizmoCamera = camera
        let editing = session.editing
        let sizing = session.toolWorkspace == .bounds
        let enabled = session.cursorMode && session.canManipulateScene && !sizing
        let hasPreview = editing?.preview != nil || editing?.presentedPreview != nil
        let entity = hasPreview ? editing?.sceneEntity : session.scenePlayer.selectedEntity ?? editing?.sceneEntity
        let pose = enabled ? entity.map(EntityPose.init) : nil
        let headPose = pose == nil ? nil : session.entityTransform.headPose(in: session, entity: entity)
        let head = headPose?.guide
        let group = editing?.displayedGroup
        let groupBounds = editing?.groupMoveUnavailable == nil ? group?.bounds : nil
        let blocks = enabled && group == nil && (editing?.selectedEntity == nil || editing?.preview?.isPlacement == true) && pose == nil
        let blockBounds = blocks || session.toolWorkspace == .search && session.cursorMode && session.canPickScene && group == nil && entity == nil
        let canTransformBlocks = blocks && editing?.selectionCaptureUnavailable == nil
        let placed = editing?.presentedPreview?.proposal.placement
        let source = placed.flatMap { value in
            value.source?.entity == nil && value.label != "Rotate" && value.source?.selection != value.selection ? value.source?.selection : nil
        }
        let box =
            hasPreview
            ? editing?.sceneEntityBox : session.scenePlayer.selectedShape.map { OutlineBox(lower: $0.lower, upper: $0.upper) } ?? editing?.sceneEntityBox
        let attachment = session.entityTransform.attachment(in: session)
        let canExpand =
            enabled && session.scenePlayer.selected == nil && editing?.selectedEntity?.id != "minecraft:player" && editing?.selectionRequest != nil
            && editing?.preview == nil && editing?.fileBusy == false && editing?.selectionCaptureUnavailable == nil
        let pivot: SIMD3<Double>? =
            if let editing, let placed, placed.source == nil, editing.placement.followsCursor,
                editing.presentedPreview?.generation == editing.previewGeneration
            {
                (placed.origin + editing.placementAnchor).vector + 0.5
            } else {
                editing?.presentedPreview?.pivot
            }
        gizmo.update(
            camera: camera, selection: enabled && group != nil ? groupBounds : canTransformBlocks ? placed?.selection ?? editing?.selection : nil,
            sourceSelection: canTransformBlocks ? source : nil,
            pose: pose, pitch: head != nil, pitchRange: headPose?.range ?? -90...90, snap: pose == nil || session.entityTransform.snap,
            pivot: pivot, box: box, target: gizmoTarget,
            rotationAxes: group != nil
                ? [] : attachment?.axes ?? (pose != nil ? session.entityTransform.supportsFacing(in: session) ? [.y] : [] : editing?.rotationAxes ?? []),
            controlBounds: session.sceneControlBounds(bounds), head: head, discrete: attachment != nil, canExpand: canExpand,
            edgePivotPicking: blocks && editing?.preview?.isPlacement == true,
            keepsPlacementOrigin: placed.map { $0.source == nil } == true && editing?.placement.followsCursor == false)
        selectionHandles.update(
            camera: camera, a: sizing ? editing?.structureBoundsEditor.bounds?.lower : editing?.cornerA,
            b: sizing ? editing?.structureBoundsEditor.bounds?.upper : editing?.cornerB,
            enabled: sizing
                ? session.cursorMode && session.canManipulateScene && editing?.currentStructureBounds != nil
                : blockBounds && editing?.preview == nil && editing?.selectedCells == nil && (editing?.selection?.volume ?? 0) > 1,
            controlBounds: session.sceneControlBounds(bounds),
            excluding: sizing ? session.sceneOverlayExclusions.map { CGRect(x: $0.minX, y: bounds.height - $0.maxY, width: $0.width, height: $0.height) } : [],
            target: gizmoTarget,
            height: editing.map { $0.height.minimum...($0.height.maximum - 1) } ?? session.heightRange,
            structure: sizing ? editing?.currentStructureBounds : nil, trimming: editing?.structureBoundsEditor.trimming == true)
        cornerLabels.update(
            camera: camera, editing: editing, enabled: blockBounds && session.sidePanelsShown,
            controlBounds: session.sceneControlBounds(bounds),
            excluding: gizmo.interactionControlRects + selectionHandles.controlRects
                + session.sceneOverlayExclusions.map { CGRect(x: $0.minX, y: bounds.height - $0.maxY, width: $0.width, height: $0.height) },
            releaseInput: { [weak session] in session?.releaseInput() })
    }

    private var transforming: Bool {
        session.entityDrag.isDragging || gizmo.isDragging || selectionHandles.isDragging || trackpadRotation.active
            || session.editing?.preview != nil && session.editing?.brushModel.strokeActive != true || session.editing?.busy == true
    }

    func sceneFrame(texture: any MTLTexture, drawable: (any CAMetalDrawable)? = nil, camera: CameraSnapshot) -> DrawableFrame {
        let editing = session.editing
        let presentation = editing?.presentedPreview
        let painting = session.selectedPointerTool == .paint
        let ghost = editing?.isStamping == true || editing?.preview?.isPlacement == true
        let brush = painting && presentation?.render != nil ? nil : brushCursor
        let preview = session.renderer?.resolvePreview(presentation?.render)
        let planes = session.clipPlanes
        let options = session.sceneViewOptions
        let buildPlane = session.canOrbitScene ? session.editing?.buildingBounds ?? session.sceneBounds : nil
        let structureBounds = session.isEmptyJigsaw ? nil : session.sceneBounds.map { session.editing?.historyInspection?.bounds ?? $0 }
        let guides =
            options.chunkColumns || options.sectionGrid || buildPlane != nil || structureBounds != nil
            ? GuideLines(
                chunks: options.chunkColumns, sections: options.sectionGrid, height: session.heightRange, buildPlane: buildPlane,
                planeY: session.isIsolatedWorkspace || session.isEmptyJigsaw ? 0 : session.editing?.buildPlaneY ?? session.sceneBounds?.lower.y,
                structureBounds: structureBounds,
                expansion: session.editing?.schematicExpansion,
                resize: session.toolWorkspace == .bounds ? session.editing?.structureBoundsEditor.draft : nil) : nil
        var frame = DrawableFrame(
            texture: texture, drawable: drawable, camera: camera,
            selection: session.canPickScene && brush == nil && !selectionHandles.isDragging ? session.editing?.overlay : nil,
            preview: preview,
            hover: !painting && !session.canBrushScene && session.editing?.isStamping != true && !transforming && session.cursorMode
                && session.inspection.shape == nil
                ? session.hoverBox : nil, brush: brush, auras: brush == nil ? entityAuras(hasPreview: preview != nil) : [], pending: pendingSelection,
            guides: guides, view: options,
            clip: planes.0, clip2: planes.1,
            fog: session.environment.fog(
                for: camera, revision: session.editing?.documentRevision ?? 0, enabled: options.fluidFog, water: options.waterFog != false,
                lava: options.lavaFog != false))
        let acceptedStroke = editing?.isolatedStrokeFeedback
        frame.strokeOutline = editing?.strokeOutline ?? acceptedStroke?.outline
        frame.previewTranslation = editing?.entityMotionOffset ?? .zero
        if session.toolWorkspace == .bounds { frame.trimmedBounds = editing?.structureBoundsEditor.outside ?? [] }
        frame.requestedDocumentRevision = editing?.documentRevision
        if let presentation {
            frame.previewKind = presentation.isHover && presentation.acceptedRevision == nil ? .hover : presentation.proposal.brush ? .brush : .edit
            frame.previewGeneration = presentation.generation
            frame.previewHasPreparedEdit = presentation.edit != nil && !presentation.awaitingSurface
            frame.previewAcceptedRevision = presentation.acceptedRevision
        }
        frame.volumeOverlay = editing?.roomVolumeOverlay
        let strokeBounds = editing?.structureStrokeBounds ?? []
        frame.stampBounds = strokeBounds.isEmpty ? acceptedStroke?.stampBounds ?? [] : strokeBounds
        if painting, ghost, frame.stampBounds.isEmpty, let bounds = editing?.presentedStampBounds {
            frame.stampBounds = [bounds]
        }
        frame.entityStroke = editing?.entityStrokePreview ?? acceptedStroke?.entities
        if let history = editing?.historyInspection {
            frame.previewTranslation = .zero
            frame.volumeOverlay = nil
            frame.strokeOutline = nil
            frame.stampBounds = []
            frame.entityStroke = nil
            frame.showsPendingEdits = false
            frame.preview = session.renderer?.resolvePreview(history.render)
            frame.previewGeneration = nil
            frame.previewHasPreparedEdit = false
            frame.previewAcceptedRevision = nil
            frame.previewKind = .edit
            frame.selection = nil
            frame.auras = []
            frame.bounds = structureBounds == nil ? history.bounds : nil
        }
        if let editing, let rotation = trackpadRotation.rotation(in: editing), let preview = trackpadRotation.preview {
            frame.preview = session.renderer?.resolvePreview(preview)
            frame.previewGeneration = nil
            frame.previewHasPreparedEdit = false
            frame.previewAcceptedRevision = nil
            frame.previewKind = .edit
            frame.previewRotation = rotation
            frame.selection = nil
            frame.stampBounds = []
        }
        let scale = Double(texture.width) / max(1, bounds.width)
        frame.pixelScale = Float(scale)
        let left = Int((session.scenePanelWidth * scale).rounded())
        if texture.width > left { frame.visibleArea = SIMD4(left, 0, texture.width - left, texture.height) }
        frame.worldEnvironment = session.sceneEnvironment
        frame.dimensionID = session.sceneDimension
        frame.isolation = session.editing?.isolationMask?.extent ?? session.editing?.isolation
        frame.presentationState = surface.presentationState
        frame.presentationActivity = surface.currentActivity == .interactive && session.isFlying ? "Flight" : surface.currentActivity.rawValue
        frame.targetFPS = surface.targetFPS > 0 ? surface.targetFPS : nil
        frame.presentationIsPrimary = session.showsScene
        frame.isolatesSceneObjects = session.editing?.isolationEntity?.id == "minecraft:player"
        if let isolation = session.editing?.isolationPresentation,
            let terrain = session.renderer?.resolveIsolation(isolation.terrain)
        {
            frame.isolatedTerrain = terrain
            frame.isolatedTerrainRevision = isolation.revision
        }
        frame.biome = session.environment.biome(at: camera.position)
        frame.effectTime = session.effectPlayback.time()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            frame.time = 0
            frame.effectTime = 0
        }
        return frame
    }

    private var pendingSelection: BlockSelection? {
        guard session.cursorMode, session.input.extending || session.editing?.selectionModel.pickingCorner == true,
            let editing = session.editing, session.canPickScene, editing.preview == nil, !editing.isStamping,
            let corner = editing.cornerA, let hover = session.hoverBlock, hover != corner
        else { return nil }
        return BlockSelection(corner, hover)
    }

    private func updateHover() {
        guard let window else {
            clearViewportHover()
            return
        }
        updateHover(at: window.mouseLocationOutsideOfEventStream)
    }

    func updateHover(at location: NSPoint) {
        guard session.acceptsSceneInput, session.cursorMode, !menuActive, let window, window.attachedSheet == nil
        else {
            clearViewportHover()
            return
        }
        guard window.isKeyWindow else {
            if session.inspection.presentingDetails { return }
            clearViewportHover()
            return
        }
        let pointer = convert(location, from: nil)
        guard bounds.contains(pointer), let target = hoverTarget else {
            clearViewportHover()
            return
        }
        guard sceneHit(at: location) === self else {
            if session.inspection.presentingDetails || session.inspection.highlightedEffect != nil { return }
            clearViewportHover()
            return
        }
        let editing = session.editing
        let planes = session.clipPlanes
        var key = HoverKey(
            camera: session.cameraPresentation, pointer: pointer, revision: editing?.documentRevision ?? 0, target: target,
            option: session.input.optionHeld, inputRevision: session.sceneInputRevision, materials: editing?.exportMaterials?.identity,
            clip: planes.0, clip2: planes.1, planeY: editing?.buildPlaneY, viewportBounds: bounds)
        if case .inspect(let tool) = target {
            key.showsCreatures = session.viewOptions.showsCreatures
            key.playerRevision = session.scenePlayer.revision
            if tool != .select {
                key.brushInput = editing?.brushEditInput(for: tool)
                key.brush = editing?.brushSettings
                key.terrainInput = editing?.terrainHoverInput
            }
        }
        let previous = hoverCadence.key?.target
        switch hoverCadence.update(key, at: .now) {
        case .unchanged: return
        case .deferred:
            surface.requestFrame()
            return
        case .ready: break
        }
        if previous?.tracksPlacement == true, !target.tracksPlacement { editing?.stopPlacementHover() }
        switch target {
        case .assembly:
            session.hoverJigsawAssembly(ray(at: location, filteringScene: false))
        case .inspect:
            session.hover(ray(at: location, filteringScene: false))
        case .stamp, .placement:
            if previous?.tracksPlacement != true { session.clearHover() }
            surface.interact()
            editing?.trackPlacement(ray(at: location))
        }
    }

    private var hoverTarget: HoverKey.Target? {
        if session.isJigsawAssembly, let scene = session.jigsawScene, scene.revision == session.application.jigsaw.revision {
            return .assembly(scene.projectID, revision: scene.revision)
        }
        guard let editing = session.editing, !editing.busy, !editing.brushModel.strokeActive, !editing.receivingStructureStroke,
            !session.entityDrag.isDragging, !gizmo.isDragging, !selectionHandles.isDragging, !trackpadRotation.active
        else { return nil }
        if session.paintCatalogShown || session.canManipulateScene {
            if editing.isStamping, editing.preview == nil {
                return .stamp(editing.placement.contentID, blocks: editing.placement.blocks, creatures: editing.placement.creatures)
            }
            if editing.placement.followsCursor, let placement = editing.preview?.placement {
                return .placement(placement.contentID, anchor: editing.placementAnchor)
            }
        }
        guard !transforming, session.canPickScene || session.canBrushScene, let tool = session.selectedPointerTool else { return nil }
        return .inspect(tool)
    }

    private func clearViewportHover() {
        if hoverCadence.key?.target.tracksPlacement == true { session.editing?.stopPlacementHover() }
        hoverCadence.reset()
        if session.isJigsawAssembly { session.hoverJigsawAssembly(nil) }
        session.clearHover()
    }

    func pointsAtScene(_ location: NSPoint) -> Bool {
        guard let hit = sceneHit(at: location) else { return false }
        return hit === self || hit.isDescendant(of: self)
    }

    private func sceneHit(at location: NSPoint) -> NSView? {
        guard bounds.contains(convert(location, from: nil)) else { return nil }
        let root = window?.contentView ?? self
        let point = root.superview?.convert(location, from: nil) ?? location
        return root.hitTest(point)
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

    func updateInput(modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        guard ownsInput else { return }
        if inputRevision != session.sceneInputRevision {
            inputRevision = session.sceneInputRevision
            gizmo.cancelGesture()
            restoreGizmo = nil
            gizmoInputRevision = nil
            selectionHandles.cancelGesture()
            boundsInputRevision = nil
            trackpadRotation.cancel()
            rotationInputRevision = nil
            selectionPress = nil
            pointerPressRevision = nil
        }
        let active = window?.isKeyWindow == true && window?.firstResponder === self && session.acceptsSceneInput && !menuActive
        if !active, session.input.active {
            session.releaseInput()
            selectionPress = nil
        }
        var input = session.input
        input.active = active
        input.optionHeld = modifiers.contains(.option)
        input.shiftHeld = modifiers.contains(.shift)
        if !input.looking {
            session.camera.keys.removeAll()
            session.camera.inputAt = nil
        }
        if !input.canSelect {
            gizmo.cancelGesture()
            selectionHandles.cancelGesture()
            if session.input.canSelect {
                session.freezePointerInput(preservingPreview: session.editing?.hasReadyPinnedPlacement == true)
            }
            selectionPress = nil
            session.editing?.cancelStroke()
            session.editing?.placement.freezePlacement()
        }
        if input != session.input { session.input = input }
        capturePointer(input.looking && !(session.canOrbitScene && !input.prefersLook))
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            clearViewportHover()
            gizmo.cancelGesture()
            selectionHandles.cancelGesture()
            capturePointer(false)
            if ownsInput {
                session.releaseInput(preservingPreview: true)
                session.inputViewport = nil
                session.focusScene = nil
                session.cancelSceneGesture = nil
            }
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
                self.eventMonitor = nil
            }
            notifications.forEach(NotificationCenter.default.removeObserver)
            notifications.removeAll()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func scrollWheel(with event: NSEvent) {
        surface.interact()
        if session.acceptsSceneInput, session.cursorMode, session.canOrbitScene, event.scrollingDeltaY != 0 {
            let amount = min(4, max(-4, event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.015 : 0.12)))
            session.zoomStructure(factor: exp(-amount))
            return
        }
        guard aiming, !event.hasPreciseScrollingDeltas, event.scrollingDeltaY != 0 else {
            super.scrollWheel(with: event)
            return
        }
        session.camera.speed = event.scrollingDeltaY > 0 ? min(1024, session.camera.speed * 2) : max(4, session.camera.speed / 2)
    }

    override func magnify(with event: NSEvent) {
        surface.interact()
        guard session.acceptsSceneInput, session.cursorMode, session.canOrbitScene else {
            super.magnify(with: event)
            return
        }
        session.zoomStructure(factor: exp(-Double(event.magnification)))
    }

    override func rotate(with event: NSEvent) {
        guard session.acceptsSceneInput, session.cursorMode, session.canManipulateScene, session.editing?.selectedEntity == nil else { return }
        guard !gizmo.isDragging, !selectionHandles.isDragging, let editing = session.editing, let camera = gizmoCamera else { return }
        if event.phase == .began || event.phase.isEmpty && !trackpadRotation.active {
            trackpadRotation.cancel()
            rotationInputRevision = session.sceneInputRevision
        }
        guard rotationInputRevision == session.sceneInputRevision else { return }
        if event.phase == .cancelled {
            trackpadRotation.cancel()
            return
        }
        trackpadRotation.motionEnabled = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard trackpadRotation.update(Double(event.rotation), camera: camera, in: editing) else { return }
        if event.phase == .ended || event.phase.isEmpty && abs(trackpadRotation.degrees) >= 45 { trackpadRotation.finish(in: editing) }
    }

    private func rotateSelection(quarters: Int) {
        guard session.input.canSelect, session.canManipulateScene, !gizmo.isDragging, !selectionHandles.isDragging, !trackpadRotation.active,
            let editing = session.editing,
            !editing.busy, !editing.blockTransform.isRunning, editing.rotationAxes.contains(.y)
        else { return }
        editing.blockTransform.rotate(around: .y, quarters: quarters, from: editing.blockTransform.rotation, in: editing)
        editing.blockTransform.finish(in: editing)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(tracking)
        self.tracking = tracking
        super.updateTrackingAreas()
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        hitTest(point, event: NSApp.currentEvent)
    }

    func hitTest(_ point: NSPoint, event: NSEvent?) -> NSView? {
        let hit = super.hitTest(point)
        let modifiers = event?.modifierFlags ?? NSEvent.modifierFlags
        if session.canPickScene, session.input.extending || modifiers.contains(.shift), hit === gizmo || hit === selectionHandles { return self }
        if session.canPickScene, let event, event.type == .leftMouseDown, event.clickCount > 1,
            let click = selectionClick, click.revision == session.sceneInputRevision,
            hypot(event.locationInWindow.x - click.point.x, event.locationInWindow.y - click.point.y) <= 4,
            hit === gizmo || hit === selectionHandles || hit === cornerLabels
        {
            return self
        }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        surface.interact()
        window?.makeFirstResponder(self)
        updateInput(modifiers: event.modifierFlags)
        pointerPressRevision = nil
        selectionClick = nil
        guard session.input.canSelect, session.palettePrompt == nil else { return }
        guard let ray = ray(at: event.locationInWindow) else { return }
        if session.isJigsawAssembly {
            session.pickJigsawAssembly(ray)
            return
        }
        pointerPressRevision = session.sceneInputRevision
        selectionPress = nil
        selectionHandles.cancelGesture()
        if session.canManipulateScene, session.canPickScene, session.entityTransform.pickLookTarget(ray, in: session) { return }
        if session.selectedPointerTool == .paint, session.editing?.beginStructureStroke(ray) == true { return }
        if session.editing?.preview?.isPlacement == true {
            guard session.canManipulateScene else { return }
            selectionPress = (event.locationInWindow, ray, false, true)
            if let editing = session.editing { session.entityDrag.begin(ray, editing: editing, session: session) }
            return
        }
        if session.canPickScene {
            selectionPress = (event.locationInWindow, ray, session.input.extending, false)
            if session.canManipulateScene, !session.input.extending, let editing = session.editing {
                session.entityDrag.begin(ray, editing: editing, session: session)
            }
        } else if session.canBrushScene {
            session.entityDrag.cancel()
            session.scenePlayer.clear()
            session.editing?.beginStroke(ray)
        }
    }
    override func mouseDragged(with event: NSEvent) {
        surface.interact()
        if aiming { mouseMoved(with: event) }
        guard pointerPressRevision == session.sceneInputRevision else { return }
        if let press = selectionPress, hypot(event.locationInWindow.x - press.point.x, event.locationInWindow.y - press.point.y) > 4 { selectionPress = nil }
        let location = event.locationInWindow
        if session.input.canSelect, !session.canBrushScene || pointsAtScene(location), let ray = ray(at: location) {
            if session.editing?.receivingStructureStroke == true {
                session.editing?.sampleStructureStroke(ray)
            } else if session.canManipulateScene, selectionPress == nil {
                session.entityDrag.move(ray)
            } else if session.canBrushScene {
                session.editing?.sampleStroke(ray)
            }
        }
    }
    override func mouseUp(with event: NSEvent) {
        surface.interact()
        defer {
            pointerPressRevision = nil
            selectionPress = nil
        }
        guard pointerPressRevision == session.sceneInputRevision else { return }
        if let press = selectionPress, session.input.canSelect {
            if press.placement {
                session.editing?.confirmPlacement(ray(at: event.locationInWindow))
            } else {
                selectionClick = (press.point, session.sceneInputRevision)
                session.pickTarget(press.ray, extending: press.extending, framing: event.clickCount == 3)
            }
        }
        selectionPress = nil
        guard session.input.canSelect else {
            session.entityDrag.cancel()
            session.editing?.cancelStroke()
            return
        }
        let location = event.locationInWindow
        let ray = ray(at: location)
        if session.editing?.receivingStructureStroke == true {
            if let ray { session.editing?.releaseStructureStroke(ray) } else { session.editing?.cancelStructureStroke() }
            return
        }
        session.entityDrag.release(ray)
        session.editing?.releaseStroke(session.canBrushScene && pointsAtScene(location) ? ray : nil)
    }
    private func entityAuras(hasPreview: Bool) -> [EntityAura] {
        guard session.canManipulateScene || session.canPickScene else { return [] }
        var result: [EntityAura] = []
        if let editing = session.editing, let shape = editing.sceneEntityShape, editing.presentedPreview == nil || hasPreview {
            result.append(EntityAura(shape: shape, selected: true, followsPreview: editing.presentedPreview != nil))
        }
        if let shape = session.scenePlayer.selectedShape { result.append(EntityAura(shape: shape, selected: true)) }
        if !transforming, session.editing?.isStamping != true, session.canPickScene, session.cursorMode, let shape = session.inspection.shape,
            session.inspection.entity != session.editing?.selectedEntity
        {
            result.append(EntityAura(shape: shape, selected: false))
        }
        return result
    }

    private var brushCursor: BrushCursor? {
        guard session.cursorMode, session.canBrushScene, let editing = session.editing, !editing.isStamping,
            let center = editing.brushCursorTarget
        else { return nil }
        let terrain: BrushCursor.Terrain?
        if editing.usesTerrainBrush {
            terrain = editing.terrainHoverOutline.map(BrushCursor.Terrain.forecast) ?? .footprint
        } else {
            terrain = nil
        }
        return BrushCursor(
            center: center, settings: editing.brushSettings,
            erase: editing.brushModel.pointerTool == .erase || editing.usesTerrainBrush && editing.brushModel.terrainOperation == .lower,
            terrain: terrain)
    }

    private func ray(at location: NSPoint?, filteringScene: Bool = true) -> BlockRay? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let point = aiming ? CGPoint(x: bounds.midX, y: bounds.midY) : convert(location ?? .zero, from: nil)
        let camera = CameraSnapshot(
            position: session.camera.position, forward: session.camera.forward,
            aspect: Float(bounds.width / bounds.height), inputAt: nil)
        var ray = camera.ray(x: point.x / bounds.width * 2 - 1, y: point.y / bounds.height * 2 - 1)
        ray.placementLook = SIMD3<Double>(camera.forward)
        ray.includesFluids = session.input.optionHeld
        ray.terrain = session.editing?.usesTerrainBrush == true
        ray.terrainGuide = session.editing?.exportMaterials?.guide
        ray.terrainCatalog = session.editing?.exportMaterials?.blockCatalog
        ray.skipsContainingSolid = true
        if let materials = session.editing?.exportMaterials {
            ray.isOpaqueVolume = { state in
                let block = RenderBlock(state: state, materials: materials)
                return block.kind == .opaque && block.occlusion.allSatisfy { $0 == .full }
            }
        }
        if let tool = session.selectedPointerTool, tool != .select { ray.maximumDistance = Double(TerrainRange.blocks * 2) }
        ray.additionalEntities = session.scenePlayer.entity.map { [$0] } ?? []
        if let shapes = session.entityShapes { ray.entityShape = { try await shapes.shape($0, forward: camera.forward) } }
        return filteringScene ? session.sceneRay(ray) : ray
    }
    override func rightMouseDown(with event: NSEvent) {
        surface.interact()
        selectionContextPress = nil
        if cancelTransientInteraction() { return }
        session.freezePointerInput(preservingPreview: session.editing?.hasReadyPinnedPlacement == true)
        selectionPress = nil
        window?.makeFirstResponder(self)
        if session.cursorMode, let target = session.selectionActionsTarget {
            selectionContextPress = (event.locationInWindow, session.sceneInputRevision, target)
            return
        }
        session.input.rightButtonHeld = true
        updateInput()
    }
    @discardableResult func cancelTransientInteraction() -> Bool {
        let stroke = session.editing?.cancelActiveStroke() == true
        let trackpad = trackpadRotation.cancel()
        let gizmoCancelled = gizmo.cancelGesture()
        let bounds = selectionHandles.isDragging
        selectionHandles.cancelGesture()
        let look = session.entityTransform.cancelLookTarget()
        let body = session.entityDrag.isActive
        session.entityDrag.cancel(restoring: true)
        selectionPress = nil
        let cancelled = stroke || trackpad || gizmoCancelled || bounds || look || body
        if cancelled {
            pointerPressRevision = nil
            selectionClick = nil
        }
        return cancelled
    }
    override func rightMouseUp(with event: NSEvent) {
        surface.interact()
        let press = selectionContextPress
        selectionContextPress = nil
        session.flushCameraTurn()
        session.input.rightButtonHeld = false
        updateInput()
        if let press, press.revision == session.sceneInputRevision, press.target == session.selectionActionsTarget,
            hypot(event.locationInWindow.x - press.point.x, event.locationInWindow.y - press.point.y) <= 4
        {
            session.toggleSelectionActions()
        }
    }
    override func mouseMoved(with event: NSEvent) {
        if aiming {
            if session.input.active, captured, pointerMotion.accept(event.timestamp, dx: event.deltaX, dy: event.deltaY) {
                surface.interact()
                session.queueCameraTurn(dx: event.deltaX, dy: event.deltaY, time: event.timestamp)
            }
        } else if session.cursorMode {
            surface.requestFrame()
        }
    }
    override func mouseEntered(with event: NSEvent) { if session.cursorMode { surface.requestFrame() } }
    override func mouseExited(with event: NSEvent) { if session.cursorMode { clearViewportHover() } }
    override func rightMouseDragged(with event: NSEvent) {
        if let press = selectionContextPress {
            guard press.revision == session.sceneInputRevision, press.target == session.selectionActionsTarget else {
                selectionContextPress = nil
                return
            }
            guard hypot(event.locationInWindow.x - press.point.x, event.locationInWindow.y - press.point.y) > 4 else { return }
            selectionContextPress = nil
            session.input.rightButtonHeld = true
            updateInput()
        }
        if session.acceptsSceneInput, session.input.active, session.input.rightButtonHeld, session.canOrbitScene, !session.input.prefersLook {
            surface.interact()
            session.queueCameraTurn(dx: event.deltaX, dy: event.deltaY, time: event.timestamp)
        } else {
            mouseMoved(with: event)
        }
    }
    override func keyDown(with event: NSEvent) {
        surface.interact()
        if event.modifierFlags.contains(.command) || session.sheet != nil || menuActive { return }
        if handleWorkspaceKey(with: event) { return }
        guard session.showsScene else { return }
        if session.cursorMode {
            let direction: SIMD2<Double>?
            switch event.keyCode {
            case ViewportKey.left: direction = SIMD2(-1, 0)
            case ViewportKey.right: direction = SIMD2(1, 0)
            case ViewportKey.down: direction = SIMD2(0, -1)
            case ViewportKey.up: direction = SIMD2(0, 1)
            default: direction = nil
            }
            let vertical = event.keyCode == ViewportKey.pageUp ? 1 : event.keyCode == ViewportKey.pageDown ? -1 : 0
            if direction != nil || vertical != 0,
                selectionHandles.nudge(direction: direction, vertical: vertical, step: event.modifierFlags.contains(.shift) ? 10 : 1)
            {
                return
            }
        }
        switch event.keyCode {
        case ViewportKey.faster: session.camera.speed = min(1024, session.camera.speed * 2)
        case ViewportKey.slower: session.camera.speed = max(4, session.camera.speed / 2)
        case ViewportKey.enter, ViewportKey.keypadEnter:
            if session.input.canSelect, !event.isARepeat {
                if session.toolWorkspace == .bounds { session.editing?.applyStructureBounds() } else { EditorCommand.apply.perform(in: session) }
            }
        case ViewportKey.backspace, ViewportKey.delete:
            if session.input.canSelect, session.canPickScene, !event.isARepeat { EditorCommand.delete.perform(in: session) }
        case ViewportKey.f: if !event.isARepeat { session.frameSelection() }
        case ViewportKey.rotate: if !event.isARepeat { rotateSelection(quarters: event.modifierFlags.contains(.shift) ? -1 : 1) }
        case ViewportKey.cornerA, ViewportKey.cornerB:
            if session.input.canSelect, session.canPickScene, !event.isARepeat {
                let p = session.camera.position
                session.editing?.setCorner(
                    BlockPosition(x: Int(floor(p.x)), y: Int(floor(p.y)), z: Int(floor(p.z))), second: event.keyCode == ViewportKey.cornerB)
            }
        default: if aiming { session.camera.keys.insert(event.keyCode) }
        }
        session.camera.inputAt = CACurrentMediaTime()
    }
    override func keyUp(with event: NSEvent) {
        surface.interact()
        session.camera.keys.remove(event.keyCode)
    }

    func handleWorkspaceKey(with event: NSEvent, editingText: Bool = false) -> Bool {
        guard event.type == .keyDown, !editingText, session.sheet == nil, !menuActive,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        switch event.keyCode {
        case ViewportKey.tab:
            guard session.acceptsSceneInput, !event.modifierFlags.contains(.shift) else { return false }
            if let responder = event.window?.firstResponder, responder !== self { return false }
            if !event.isARepeat {
                session.toggleLook()
                updateInput()
            }
            return true
        case ViewportKey.escape:
            guard !event.isARepeat else { return true }
            if cancelTransientInteraction() { return true }
            session.escapeWorkspace()
        case ViewportKey.map:
            guard session.editing != nil else { return false }
            if !event.isARepeat { session.toggleMap() }
        case ViewportKey.palette:
            guard session.canChangeEditorMode else { return false }
            if !event.isARepeat { session.openPalette() }
        case ViewportKey.individual:
            guard session.acceptsSceneInput, !event.modifierFlags.contains(.shift) else { return false }
            if !event.isARepeat { session.toggleSelectionActions() }
        case ViewportKey.structure:
            guard session.editing != nil else { return false }
            if !event.isARepeat { WorkspaceCommand.structure.perform(in: session) }
        case ViewportKey.f:
            guard session.maps.shown else { return false }
            if !event.isARepeat { session.maps.centerOnCamera() }
        case ViewportKey.console:
            guard session.acceptsSceneInput, event.modifierFlags.contains(.shift) else { return false }
            if !event.isARepeat { session.startLooking() }
        default: return false
        }
        return true
    }
    override func becomeFirstResponder() -> Bool {
        hoverCadence.reset()
        return super.becomeFirstResponder()
    }
    override func resignFirstResponder() -> Bool {
        selectionPress = nil
        selectionContextPress = nil
        capturePointer(false)
        scheduleInputUpdate()
        return super.resignFirstResponder()
    }

    private func scheduleInputUpdate() {
        Task { @MainActor [weak self] in self?.updateInput() }
    }
}

struct ViewportHost: NSViewRepresentable {
    let session: DocumentSession
    func makeNSView(context: Context) -> MetalViewport { MetalViewport(session: session) }
    func updateNSView(_ nsView: MetalViewport, context: Context) {}
}
