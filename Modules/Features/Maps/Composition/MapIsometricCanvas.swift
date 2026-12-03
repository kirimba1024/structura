import Concurrency
import Formats
import Maps
import MapsCore
import Meshing
import MetalKit
import PixelUI
import Rendering
import SwiftUI
import Voxel
import WorldModel

struct MapIsometricCanvas: View {
    @Bindable var session: DocumentSession
    var inputExclusions: [CGRect] = []
    @State private var translation = CGSize.zero
    @State private var navigation = MapIsometricNavigation()

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let input = MapPointerContext(session)
            let base = session.maps.isometricRegion(size: size)
            let dragOffset = SIMD2(translation.width / max(1, size.width), translation.height / max(1, size.height))
            let region = IsometricMapRegion(
                center: base.panned(dragOffset), span: base.span, turn: base.turn, aspect: base.aspect)
            IsometricMetalLayer(
                renderer: session.renderer, region: region, entityKeys: visibleEntityKeys, grid: session.maps.chunkGrid,
                revision: session.editing?.documentRevision ?? 0, progress: session.progress, contentRevision: session.mapContentRevision,
                didPresent: { region in
                    if region == nil { navigation.cancel() }
                    navigation.presentedRegion = region
                },
                reportIssue: { session.issues.report($0, code: "map.graphics") }
            )
            .contentShape(Rectangle())
            .background(
                MapScrollInput(
                    enabled: true, zoomOnly: false,
                    click: { point, size, count, _ in
                        navigation.click(point, size: size, in: session, count: count)
                    },
                    exclusions: inputExclusions, isCurrent: { MapPointerContext(session) == input },
                    pan: { drag in
                        switch drag {
                        case .changed(let offset): translation = offset
                        case .ended(let offset):
                            session.maps.pan(offset, size: size)
                            translation = .zero
                        case .cancelled: translation = .zero
                        }
                    }
                ) { motion, point, size in
                    session.maps.scroll(
                        motion, size: size, projection: .top, anchor: SIMD2(point.x / size.width, point.y / size.height), dragOffset: dragOffset)
                }
            )
            .onChange(of: input) { _, _ in
                translation = .zero
                navigation.cancel()
            }
            .onChange(of: region) { navigation.cancel() }
            .onDisappear {
                navigation.cancel()
                navigation.presentedRegion = nil
            }
        }.clipped()
    }

    private var visibleEntityKeys: Set<Data>? {
        guard !session.maps.entityFilter.isAll, let frame = session.maps.contents[.top]?.frame else { return nil }
        return Set(session.maps.visibleEntities(frame).compactMap { $0.entity }.compactMap { try? EntityTree.renderKey($0) })
    }

}

private struct IsometricMetalLayer: NSViewRepresentable {
    let renderer: MetalRenderer?
    let region: IsometricMapRegion
    let entityKeys: Set<Data>?
    let grid: Bool
    let revision: UInt64
    let progress: Double
    let contentRevision: UInt64
    let didPresent: @MainActor (IsometricMapRegion?) -> Void
    let reportIssue: @MainActor (String) -> Void

    func makeNSView(context: Context) -> IsometricMetalView { IsometricMetalView(reportIssue: reportIssue) }
    static func dismantleNSView(_ view: IsometricMetalView, coordinator: ()) { view.setActive(false) }
    func updateNSView(_ view: IsometricMetalView, context: Context) {
        view.reportIssue = reportIssue
        view.didPresent = didPresent
        view.update(
            renderer: renderer, region: region, entityKeys: entityKeys, grid: grid, revision: revision, progress: progress, contentRevision: contentRevision)
    }
}

class IsometricMetalView: MTKView, MTKViewDelegate {
    private struct Image {
        let layout: IsometricImageLayout
        let texture: any MTLTexture
        let source: IsometricMapRegion
        let viewport: CGSize
        let generation: UInt64
    }
    var renderer: MetalRenderer?
    var region: IsometricMapRegion?
    var entityKeys: Set<Data>?
    var grid = false
    private var revision: UInt64 = 0
    private var progress = 0.0
    private var contentRevision: UInt64 = 0
    private var generation: UInt64 = 0
    private var presenter: MapImagePresenter?
    private var image: Image?
    private var spare: (any MTLTexture)?
    private var graphicsSetup: Task<Void, Never>?
    private(set) var imageTask: Task<Void, Never>?
    private var rebuilding = false
    private var active = true
    private var renderEpoch: UInt64 = 0
    private let renderTerrain: @MainActor (MetalRenderer, DrawableFrame) async -> String?
    private var presenting = false
    private var needsImage = false
    private var dirty = false
    private var lastFailure: String?
    private var lastPresentedAt = 0.0
    var reportIssue: @MainActor (String) -> Void
    var didPresent: @MainActor (IsometricMapRegion?) -> Void = { _ in }
    private(set) var terrainDraws = 0
    var textureAllocations: Int { presenter?.textureAllocations ?? 0 }
    var cachedRegion: IsometricMapRegion? { image?.layout.region }

    init(
        reportIssue: @escaping @MainActor (String) -> Void = { _ in },
        renderTerrain: @escaping @MainActor (MetalRenderer, DrawableFrame) async -> String? = IsometricMetalView.renderTerrain
    ) {
        self.reportIssue = reportIssue
        self.renderTerrain = renderTerrain
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        MetalSurface.configureOnDemand(self)
        let background = RenderingResources.editorSky
        clearColor = MTLClearColorMake(background.x, background.y, background.z, 1)
        delegate = self
        guard let device else {
            fail("Isometric map graphics are unavailable")
            return
        }
        let compute = WorkPool.graphics
        graphicsSetup = Task { [weak self] in
            do {
                let pipeline = try await compute.run { try MapImagePresenter.preparePipeline(device: device) }
                guard let self else { return }
                presenter = try MapImagePresenter(device: device, pipeline: pipeline)
                scheduleImage()
            } catch is CancellationError {
            } catch { self?.fail("Unable to prepare the isometric map: " + error.localizedDescription) }
        }
    }
    required init(coder: NSCoder) { fatalError("Map views are created programmatically") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setActive(window != nil)
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        if value {
            refresh()
        } else {
            renderEpoch &+= 1
            didPresent(nil)
            imageTask?.cancel()
            if !rebuilding { imageTask = nil }
            needsImage = false
            dirty = false
        }
    }

    static func camera(_ region: IsometricMapRegion) -> CameraSnapshot {
        CameraSnapshot(
            position: region.eye, forward: SIMD3<Float>(region.forward), aspect: Float(region.aspect), inputAt: nil,
            orthographicSpan: Float(region.span / region.aspect))
    }

    func update(
        renderer: MetalRenderer?, region: IsometricMapRegion, entityKeys: Set<Data>?, grid: Bool, revision: UInt64, progress: Double,
        contentRevision: UInt64 = 0
    ) {
        let contentChanged =
            self.renderer !== renderer || self.entityKeys != entityKeys || self.grid != grid
            || self.revision != revision || self.progress != progress || self.contentRevision != contentRevision
        let regionChanged = self.region != region
        if self.renderer !== renderer {
            image = nil
            renderEpoch &+= 1
            didPresent(nil)
            imageTask?.cancel()
            if !rebuilding { imageTask = nil }
        }
        if contentChanged { generation &+= 1 }
        self.renderer = renderer
        self.region = region
        self.entityKeys = entityKeys
        self.grid = grid
        self.revision = revision
        self.progress = progress
        self.contentRevision = contentRevision
        if contentChanged || regionChanged { refresh(redraw: regionChanged || image == nil) }
    }

    func refresh(redraw: Bool = true) {
        needsImage = true
        if redraw { dirty = true }
        guard active else { return }
        if redraw { setNeedsDisplay(bounds) }
        scheduleImage()
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { refresh() }

    func draw(in view: MTKView) {
        guard active, !presenting, let region else { return }
        if IsometricImageLayout(region: region, viewport: SIMD2(Int(drawableSize.width), Int(drawableSize.height))) == nil {
            drawDirectly()
            return
        }
        guard let presenter, let image, image.layout.covers(region), let drawable = currentDrawable, let descriptor = currentRenderPassDescriptor else {
            return
        }
        guard let command = presenter.queue.makeCommandBuffer(), encodeImage(descriptor: descriptor, command: command) else { return }
        let epoch = renderEpoch
        presenting = true
        dirty = false
        command.addCompletedHandler { [weak self] completed in
            let error = completed.error?.localizedDescription
            Task { @MainActor [weak self] in self?.finishPresentation(epoch: epoch, error: error) }
        }
        observePresentation(drawable, region: region)
        command.present(drawable)
        command.commit()
    }

    private func drawDirectly() {
        guard let renderer, let region, let drawable = currentDrawable,
            var frame = sceneFrame(texture: drawable.texture, drawable: drawable, region: region)
        else { return }
        let epoch = renderEpoch
        image = nil
        spare = nil
        presenting = true
        dirty = false
        frame.retry = DrawableFrame.Retry(owner: ObjectIdentifier(self)) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, active, epoch == renderEpoch else { return }
                dirty = true
                if !presenting { setNeedsDisplay(bounds) }
            }
        }
        observePresentation(drawable, region: region)
        Task { [weak self] in
            guard let self else { return }
            guard active, epoch == renderEpoch else {
                finishPresentation(epoch: epoch, error: nil)
                return
            }
            do {
                if try await renderer.renderIfSlotAvailable(frame) == .completed { terrainDraws += 1 }
                finishPresentation(epoch: epoch, error: nil)
            } catch is CancellationError {
                finishPresentation(epoch: epoch, error: nil)
            } catch {
                finishPresentation(epoch: epoch, error: error.localizedDescription)
            }
        }
    }

    private func finishPresentation(epoch: UInt64, error: String?) {
        presenting = false
        guard active else { return }
        if let error, epoch == renderEpoch { fail("Unable to display the isometric map: " + error) }
        if dirty { setNeedsDisplay(bounds) }
        if needsImage, imageTask == nil { scheduleImage() }
    }

    private func observePresentation(_ drawable: any CAMetalDrawable, region: IsometricMapRegion) {
        let epoch = renderEpoch
        drawable.addPresentedHandler { [weak self] shown in
            let time = shown.presentedTime
            Task { @MainActor [weak self] in
                guard let self, active, epoch == renderEpoch, time > lastPresentedAt else { return }
                lastPresentedAt = time
                didPresent(region)
            }
        }
    }

    @discardableResult func encodeImage(descriptor: MTLRenderPassDescriptor, command: any MTLCommandBuffer) -> Bool {
        guard let presenter, let image, let region, image.layout.covers(region), let rect = image.layout.rect(in: region) else { return false }
        return presenter.encode(image: image.texture, rect: rect, descriptor: descriptor, command: command)
    }

    func waitUntilIdle() async {
        await graphicsSetup?.value
        while let task = imageTask { await task.value }
    }

    static func renderTerrain(_ renderer: MetalRenderer, _ frame: DrawableFrame) async -> String? {
        do {
            try await renderer.renderTexture(frame)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var hasExactImage: Bool {
        image?.generation == generation && image?.source == region && image?.viewport == drawableSize
    }

    private func scheduleImage() {
        guard active, needsImage, renderer != nil, presenter != nil, let region, drawableSize.width > 0, drawableSize.height > 0 else { return }
        if hasExactImage {
            needsImage = false
            if !rebuilding {
                imageTask?.cancel()
                imageTask = nil
            }
            return
        }
        guard !rebuilding else { return }
        imageTask?.cancel()
        let delay = image?.layout.covers(region) == true ? Duration.milliseconds(120) : .zero
        imageTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self else { return }
            guard active else {
                imageTask = nil
                return
            }
            guard !presenting else {
                imageTask = nil
                return
            }
            rebuilding = true
            await rebuildImage()
            rebuilding = false
            imageTask = nil
            if needsImage { scheduleImage() }
        }
    }

    private func rebuildImage() async {
        guard let renderer, let region, let presenter,
            let layout = IsometricImageLayout(region: region, viewport: SIMD2(Int(drawableSize.width), Int(drawableSize.height)))
        else {
            needsImage = false
            return
        }
        let ticket = generation
        let viewport = drawableSize
        let epoch = renderEpoch
        needsImage = false
        do {
            if spare?.width != layout.size.x || spare?.height != layout.size.y { spare = nil }
            let target = try presenter.target(size: layout.size, reusing: spare)
            spare = nil
            guard let frame = sceneFrame(texture: target, region: layout.region) else { return }
            terrainDraws += 1
            let error = await renderTerrain(renderer, frame)
            guard active, epoch == renderEpoch, !Task.isCancelled else {
                spare = target
                return
            }
            guard self.renderer === renderer, ticket == generation else {
                spare = target
                needsImage = true
                return
            }
            if hasExactImage {
                spare = target
                return
            }
            if let error {
                spare = target
                fail("Unable to render the isometric map: " + error)
                return
            }
            spare = image?.texture
            image = Image(layout: layout, texture: target, source: region, viewport: viewport, generation: ticket)
            lastFailure = nil
            dirty = true
            setNeedsDisplay(bounds)
            needsImage = self.region != region || viewport != drawableSize
        } catch { fail("Unable to prepare the isometric map image: " + error.localizedDescription) }
    }

    func sceneFrame(texture: any MTLTexture, drawable: (any CAMetalDrawable)? = nil, region: IsometricMapRegion? = nil) -> DrawableFrame? {
        guard let region = region ?? self.region else { return nil }
        var frame = DrawableFrame(texture: texture, drawable: drawable, camera: Self.camera(region))
        frame.view.animatedTextures = false
        frame.view.surfaceGrid = grid
        frame.visibleEntityKeys = entityKeys
        frame.presentationIsPrimary = false
        return frame
    }

    private func fail(_ message: String) {
        guard lastFailure != message else { return }
        lastFailure = message
        reportIssue(message)
    }
}
