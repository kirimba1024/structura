import AppKit
import Atlas
import AtlasCore
import Concurrency
import Maps
import Observation
import PixelUI
import SwiftUI

extension EnvironmentValues {
    fileprivate var atlasPaper: Color.Resolved { Appearance.paper.resolve(in: self) }
}

struct WorldAtlasWorkspace: View {
    @Environment(\.atlasPaper) private var paper
    @Environment(\.displayScale) private var displayScale
    @Bindable var session: DocumentSession
    let embedded: Bool
    let controlsHeight: CGFloat
    @State private var pointer: WorldAtlasPointer
    @State private var canvasSize = CGSize(width: 720, height: 480)
    @State private var drawables: [WorldAtlasDrawable] = []
    @State private var footprintBitmap: CGImage?
    @State private var overviewBitmaps: [Int: CGImage] = [:]
    @State private var helpShown = false
    static let instructions =
        "Drag to pan. Scroll or pinch to zoom. Double-click a saved area to check its surface and move the scene camera while the map loads. Visible areas get priority and gain detail as you zoom in. M or Esc returns to 3D. Returning to the globe keeps progress and position. Refresh checks for new saved terrain. A checkerboard marks unknown coverage."

    init(session: DocumentSession, embedded: Bool = false, controlsHeight: CGFloat = 0, pointer: WorldAtlasPointer = WorldAtlasPointer()) {
        self.session = session
        self.embedded = embedded
        self.controlsHeight = controlsHeight
        _pointer = State(initialValue: pointer)
        _footprintBitmap = State(initialValue: session.atlas.footprint.flatMap(Self.footprint))
        _overviewBitmaps = State(
            initialValue: Dictionary(
                uniqueKeysWithValues:
                    session.atlas.overviews.compactMap { value in Self.overview(value).map { (value.step, $0) } }))
    }

    private var atlas: WorldAtlasSession { session.atlas }
    private struct RasterRequest: Hashable, Sendable {
        let owner: ObjectIdentifier
        let revision: UInt64
        let paper: SIMD4<Float>
    }
    private var rasterRequest: RasterRequest {
        return RasterRequest(
            owner: ObjectIdentifier(atlas), revision: atlas.imageRevision,
            paper: SIMD4(paper.linearRed, paper.linearGreen, paper.linearBlue, paper.opacity))
    }
    var body: some View {
        Group {
            if embedded {
                annotatedCanvas
            } else {
                VStack(spacing: 0) {
                    PixelActionLayout {
                        PixelActionGroup {
                            IconActionButton(CommandIcon.back.symbol, title: "Back · Esc", detail: "Return to 3D. Atlas progress and position are kept.") {
                                session.closeAtlas()
                            }
                        }
                        WorldAtlasNavigation(session: session)
                        PixelActionGroup {
                            IconActionButton("info.circle", title: "Atlas help", detail: Self.instructions) { helpShown.toggle() }
                                .hintPopover(isPresented: $helpShown) {
                                    Text(Self.instructions).font(Appearance.note).padding(12).frame(width: 280).background(Appearance.paper)
                                }
                        }
                    }.padding(8)
                    annotatedCanvas
                }
            }
        }.background(Appearance.paper).frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { if embedded, session.atlasShown { atlas.resume() } }
            .onDisappear { if embedded { atlas.pause() } }
            .task(id: rasterRequest) { await prepareImages(rasterRequest) }
            .onChange(of: atlas.imageRevision) { _, _ in if atlas.images.isEmpty { drawables = [] } }
            .onChange(of: atlas.footprint, initial: true) { _, value in footprintBitmap = value.flatMap(Self.footprint) }
            .onChange(of: atlas.overviews, initial: true) { _, values in
                overviewBitmaps = Dictionary(uniqueKeysWithValues: values.compactMap { value in Self.overview(value).map { (value.step, $0) } })
            }
    }

    private func prepareImages(_ request: RasterRequest) async {
        let images = Array(atlas.images.values)
        let cached = Dictionary(uniqueKeysWithValues: drawables.filter { $0.paper == request.paper }.map { ($0.image.id, $0) })
        do {
            let result = try await WorldAtlasRaster.work.runCancellable { check in
                try images.map { image in
                    try check()
                    return try cached[image.id]
                        ?? WorldAtlasDrawable(image: image, paper: request.paper, bitmap: WorldAtlasRaster.bitmap(image, paper: request.paper, check: check))
                }
            }
            guard !Task.isCancelled, rasterRequest == request else { return }
            drawables = result.sorted { $0.image.key.level > $1.image.key.level }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, rasterRequest == request else { return }
            session.issues.report("Unable to prepare atlas images: " + error.localizedDescription)
        }
    }

    private var annotatedCanvas: some View {
        canvas
            .overlay(alignment: .topLeading) { WorldAtlasCursorReadout(atlas: atlas, pointer: pointer, canvasSize: canvasSize) }
            .overlay(alignment: .top) {
                if WorldAtlasStatus.shown(atlas) {
                    WorldAtlasStatus(atlas: atlas).padding(8).background(Appearance.paper).padding(.top, embedded ? controlsHeight : 8)
                }
            }
    }

    private var canvas: some View {
        WorldAtlasCanvas(
            session: session, drawables: drawables, footprintBitmap: footprintBitmap,
            overviewBitmaps: overviewBitmaps, pointer: pointer, canvasSize: $canvasSize)
    }

    private static func footprint(_ value: AtlasFootprint) -> CGImage? {
        let pixels = Data(value.density.flatMap { [UInt8(100), 126, 145, $0 == 0 ? 0 : 96 + $0 / 2] })
        guard let provider = CGDataProvider(data: pixels as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: value.width, height: value.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: value.width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }
    private static func overview(_ value: AtlasOverview) -> CGImage? {
        guard let provider = CGDataProvider(data: value.rgba as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: value.width, height: value.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: value.width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }
}

@Observable @MainActor final class WorldAtlasPointer {
    var point: CGPoint?
}

private struct WorldAtlasCanvas: View {
    @Environment(\.displayScale) private var displayScale
    let session: DocumentSession
    let drawables: [WorldAtlasDrawable]
    let footprintBitmap: CGImage?
    let overviewBitmaps: [Int: CGImage]
    let pointer: WorldAtlasPointer
    @Binding var canvasSize: CGSize
    private var atlas: WorldAtlasSession { session.atlas }
    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                if atlas.running || atlas.stopped, let footprint = atlas.footprint, let bitmap = footprintBitmap {
                    let scale = atlas.viewport.blocksPerPoint
                    let rect = CGRect(
                        x: size.width / 2 + (Double(footprint.origin[0]) - atlas.viewport.center.x) / scale,
                        y: size.height / 2 + (Double(footprint.origin[1]) - atlas.viewport.center.y) / scale,
                        width: Double(footprint.width * footprint.step) / scale, height: Double(footprint.height * footprint.step) / scale)
                    context.draw(Image(decorative: bitmap, scale: 1).interpolation(.none), in: rect)
                }
                if atlas.running || atlas.stopped {
                    for overview in atlas.overviews {
                        guard let bitmap = overviewBitmaps[overview.step] else { continue }
                        let scale = atlas.viewport.blocksPerPoint
                        let rect = CGRect(
                            x: size.width / 2 + (Double(overview.origin[0]) - atlas.viewport.center.x) / scale,
                            y: size.height / 2 + (Double(overview.origin[1]) - atlas.viewport.center.y) / scale,
                            width: Double(overview.width * overview.step) / scale, height: Double(overview.height * overview.step) / scale)
                        context.draw(Image(decorative: bitmap, scale: 1).interpolation(.low), in: rect)
                    }
                }
                for drawable in atlas.images.isEmpty ? [] : drawables {
                    let image = drawable.image
                    let key = image.key
                    let scale = atlas.viewport.blocksPerPoint
                    let rect = CGRect(
                        x: size.width / 2 + (Double(key.x * key.span) - atlas.viewport.center.x) / scale,
                        y: size.height / 2 + (Double(key.z * key.span) - atlas.viewport.center.y) / scale,
                        width: Double(key.span) / scale, height: Double(key.span) / scale)
                    let interpolation: Image.Interpolation = Double(key.step) / scale * displayScale >= 4 ? .none : .low
                    if let bitmap = drawable.bitmap { context.draw(Image(decorative: bitmap, scale: 1).interpolation(interpolation), in: rect) }
                }
            }.background(WorldAtlasBackground()).overlay {
                WorldAtlasInput(
                    pan: { atlas.pan($0) }, zoom: { factor, point in atlas.zoom(factor, at: SIMD2(Double(point.x), Double(point.y))) },
                    navigate: { session.goToAtlasPoint(SIMD2(Double($0.x), Double($0.y))) }, hover: { pointer.point = $0 }, back: { session.closeAtlas() })
            }
            .onChange(of: geometry.size, initial: true) { _, value in
                canvasSize = value
                atlas.resize(SIMD2(Double(value.width), Double(value.height)), displayScale: displayScale)
            }
            .onChange(of: displayScale) { _, value in atlas.resize(SIMD2(Double(canvasSize.width), Double(canvasSize.height)), displayScale: value) }
        }
    }
}

private struct WorldAtlasBackground: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Appearance.paper))
            var checks = Path()
            for y in stride(from: 0.0, to: size.height, by: 24) {
                for x in stride(from: 0.0, to: size.width, by: 24) where Int(x / 24 + y / 24) & 1 == 0 {
                    checks.addRect(CGRect(x: x, y: y, width: 24, height: 24))
                }
            }
            context.fill(checks, with: .color(Appearance.ink.opacity(0.06)))
        }
    }
}

private struct WorldAtlasCursorReadout: View {
    let atlas: WorldAtlasSession
    let pointer: WorldAtlasPointer
    let canvasSize: CGSize

    var body: some View {
        if let point = pointer.point {
            let world = atlas.viewport.world(at: SIMD2(Double(point.x), Double(point.y)), size: SIMD2(Double(canvasSize.width), Double(canvasSize.height)))
            let text = "X \(Int(floor(world.x)))  Z \(Int(floor(world.y)))"
            if let rect = MapCursorReadout.rect(for: text, at: point, in: canvasSize) { MapCursorReadout(text: text, rect: rect) }
        }
    }
}

private struct WorldAtlasStatus: View {
    let atlas: WorldAtlasSession

    static func shown(_ atlas: WorldAtlasSession) -> Bool {
        atlas.running || atlas.refinementProgress != nil || atlas.paused || atlas.stopped || atlas.failure != nil || atlas.pointFailure != nil
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(statusTitle).font(Appearance.note).lineLimit(3)
                if atlas.running, let progress = atlas.progress, let total = progress.total, total > 0 {
                    ProgressView(value: Double(progress.completed), total: Double(total)).frame(width: 80)
                    Text(Double(progress.completed) / Double(total), format: .percent.precision(.fractionLength(0))).font(Appearance.note).monospacedDigit()
                } else if atlas.running, !atlas.paused {
                    ProgressView().controlSize(.small)
                }
            }
            if atlas.running, let state = atlas.cacheState { Text(state.message).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(2) }
            if let message = atlas.pointFailure { Text(message).font(Appearance.note).foregroundStyle(.red).lineLimit(2) }
        }.hoverHint(atlas.status + "\n" + coverage).accessibilityLabel(atlas.status)
    }

    private var coverage: String {
        if (atlas.running || atlas.stopped) && atlas.overview != nil { return "Partial coarse colors · detail is loading" }
        if atlas.footprint != nil && (atlas.running || atlas.stopped) { return "Saved areas · map colors are loading" }
        return "Saved overview · checkerboard is unknown"
    }

    private var statusTitle: String {
        if let failure = atlas.failure { return failure }
        if atlas.paused { return "Map paused" }
        if atlas.stopped { return "Map stopped" }
        if !atlas.running, atlas.refinementProgress != nil { return "Refining visible terrain" }
        guard atlas.running, let progress = atlas.progress else { return atlas.manifest == nil ? "World atlas" : "Saved world overview" }
        switch progress.phase {
        case .checking: return "Checking saved world"
        case .resources: return "Loading map colors"
        case .catalog: return "Finding saved areas"
        case .building: return atlas.cacheState == .compatible ? "Loading cached map" : "Drawing map"
        case .finishing: return "Finishing overview"
        case .refining: return "Refining visible terrain"
        }
    }
}

struct WorldAtlasNavigation: View {
    @Bindable var session: DocumentSession
    private var atlas: WorldAtlasSession { session.atlas }
    var body: some View {
        PixelActionGroup {
            IconActionButton(
                CommandIcon.refresh.symbol, title: "Refresh saved world",
                detail: "Read new saved terrain. Returning to the globe continues the existing overview.",
                disabledReason: atlas.running ? "Finish the current overview before refreshing saved terrain" : nil
            ) { atlas.refresh() }
            IconActionButton(
                atlas.paused ? CommandIcon.resume.symbol : CommandIcon.pause.symbol, title: atlas.paused ? "Resume atlas" : "Pause atlas",
                detail: "Keep the current progress and continue from the same point.", selected: atlas.paused,
                disabledReason: atlas.running || atlas.refinementProgress != nil || atlas.paused ? nil : "No atlas preparation is running"
            ) { if atlas.paused { atlas.resume() } else { atlas.pause() } }
            IconActionButton(CommandIcon.zoomOut.symbol, title: "Zoom atlas out", detail: "Show a wider part of the saved world.") { atlas.zoom(0.5) }
            IconActionButton(CommandIcon.zoomIn.symbol, title: "Zoom atlas in", detail: "Inspect the saved overview at a larger scale.") { atlas.zoom(2) }
            IconActionButton(
                CommandIcon.frameSelection.symbol, title: "Fit saved world", detail: "Fit all saved areas without moving the scene camera.",
                disabledReason: atlas.index == nil && atlas.footprint == nil ? "Wait for the saved area index" : nil
            ) { atlas.fit() }
            IconActionButton(
                "trash", title: "Clear atlas cache", detail: "Remove the derived overview. The saved world, edits and history stay unchanged.",
                disabledReason: atlas.running && !atlas.paused ? "Pause atlas preparation before clearing its cache" : nil
            ) { atlas.clearCache() }
        }
    }
}

private struct WorldAtlasDrawable: @unchecked Sendable {
    let image: WorldAtlasImage
    let paper: SIMD4<Float>
    let bitmap: CGImage?
}

private struct WorldAtlasInput: NSViewRepresentable {
    let pan: (SIMD2<Double>) -> Void
    let zoom: (Double, CGPoint) -> Void
    let navigate: (CGPoint) -> Void
    let hover: (CGPoint?) -> Void
    let back: () -> Void

    func makeNSView(context: Context) -> WorldAtlasPointerView { WorldAtlasPointerView() }
    func updateNSView(_ view: WorldAtlasPointerView, context: Context) {
        view.pan = pan
        view.zoom = zoom
        view.navigate = navigate
        view.hover = hover
        view.back = back
    }
}

final class WorldAtlasPointerView: NSView {
    var pan: ((SIMD2<Double>) -> Void)?
    var zoom: ((Double, CGPoint) -> Void)?
    var navigate: ((CGPoint) -> Void)?
    var hover: ((CGPoint?) -> Void)?
    var back: (() -> Void)?
    private var pressed: CGPoint?
    private var dragPoint: CGPoint?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        pressed = point
        dragPoint = nil
        hover?(point)
    }
    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hover?(point)
        guard let pressed, dragPoint != nil || !MapInteraction.isClick(from: pressed, to: point) else { return }
        let previous = dragPoint ?? pressed
        dragPoint = point
        pan?(SIMD2(Double(point.x - previous.x), Double(point.y - previous.y)))
    }
    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let start = pressed
        let dragged = dragPoint != nil
        pressed = nil
        dragPoint = nil
        hover?(point)
        if event.clickCount == 2, let start, !dragged, bounds.contains(point), MapInteraction.isClick(from: start, to: point) {
            navigate?(point)
        }
    }
    override func mouseEntered(with event: NSEvent) { hover?(convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { hover?(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover?(nil) }
    override func scrollWheel(with event: NSEvent) { zoom?(pow(1.02, -event.scrollingDeltaY), convert(event.locationInWindow, from: nil)) }
    override func magnify(with event: NSEvent) { zoom?(max(0.1, 1 + event.magnification), convert(event.locationInWindow, from: nil)) }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { back?() } else { super.keyDown(with: event) } }
}
